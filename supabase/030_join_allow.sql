-- 030 (23 Dec 2026): invite by Home card + link, Join, the Head's Allow, entry for some days only, leave a Home.
-- 50 people in one Home (was 10). Applied to Techno X.
create or replace function hx_members_cap() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if (select count(*) from hx_members where household_id=new.household_id) >= 50 then
    raise exception 'home full: max 50 people';
  end if;
  return new;
end $$;

alter table hx_acc_members add column if not exists until timestamptz;
create table if not exists hx_home_links(key text primary key, household_id uuid not null references hx_households(id) on delete cascade,
  made_by text not null, days int not null default 0, created_at timestamptz not null default now());
create index if not exists hx_home_links_h on hx_home_links(household_id);
create table if not exists hx_join_reqs(id uuid primary key default gen_random_uuid(), household_id uuid not null references hx_households(id) on delete cascade,
  account_id uuid not null references hx_accounts(id) on delete cascade, name text not null, days int not null default 0,
  status text not null default 'wait', created_at timestamptz not null default now(), decided_at timestamptz, decided_by text, member_id text);
create index if not exists hx_join_reqs_h on hx_join_reqs(household_id,status);
create index if not exists hx_join_reqs_a on hx_join_reqs(account_id,status);
alter table hx_home_links enable row level security;
alter table hx_join_reqs enable row level security;
revoke all on hx_home_links, hx_join_reqs from public, anon, authenticated;

create or replace function hx_is_head(p_hid uuid, p_mid text) returns boolean language sql stable security definer set search_path to 'public' as $$
  select coalesce((select coalesce(m.adm,false) or (coalesce(m.fam,false) and not exists(select 1 from hx_members x where x.household_id=p_hid and x.adm))
    from hx_members m where m.household_id=p_hid and m.id=p_mid),false) $$;
create or replace function hx_home_nm(p_hid uuid) returns text language sql stable security definer set search_path to 'public' as $$
  select coalesce(nullif((select d.data->>'v' from hx_docs d where d.household_id=p_hid and d.col='prefs' and d.id='hname' and not d.deleted),''),
    (select name from hx_households where id=p_hid)) $$;

-- the Head makes (or gets again) the Home's link. p_days 0 = always, else the entry ends after that many days.
create or replace function hx_home_link(p_token text, p_days int) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record; k text; d int := greatest(0,least(coalesce(p_days,0),365));
begin
  select * into s from hx_sess(p_token);
  if not hx_is_head(s.hid,s.mid) then return jsonb_build_object('error','head'); end if;
  if exists(select 1 from hx_households where id=s.hid and personal_of is not null) then return jsonb_build_object('error','personal'); end if;
  select key into k from hx_home_links where household_id=s.hid and days=d order by created_at desc limit 1;
  if k is null then
    k := encode(gen_random_bytes(12),'hex');
    insert into hx_home_links(key,household_id,made_by,days) values(k,s.hid,s.mid,d);
  end if;
  return jsonb_build_object('key',k,'days',d,'home_name',hx_home_nm(s.hid));
end $$;

create or replace function hx_join_peek(p_key text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare l hx_home_links;
begin
  select * into l from hx_home_links where key=left(coalesce(p_key,''),40);
  if l.key is null then return jsonb_build_object('error','none'); end if;
  return jsonb_build_object('home_name',hx_home_nm(l.household_id),'days',l.days);
end $$;

create or replace function hx_join_ask(p_acc text, p_key text, p_name text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare a uuid; l hx_home_links; nm text; c text;
begin
  a := hx_acc_sess(p_acc);
  select * into l from hx_home_links where key=left(coalesce(p_key,''),40);
  if l.key is null then return jsonb_build_object('error','none'); end if;
  select code into c from hx_households where id=l.household_id;
  if exists(select 1 from hx_acc_members am join hx_members m on m.household_id=am.household_id and m.id=am.member_id
            where am.account_id=a and am.household_id=l.household_id and (am.until is null or am.until>now())) then
    return jsonb_build_object('already',true,'code',c,'home_name',hx_home_nm(l.household_id));
  end if;
  if (select count(*) from hx_members where household_id=l.household_id) >= 50 then return jsonb_build_object('error','full'); end if;
  nm := left(nullif(trim(coalesce(p_name,'')),''),40);
  if nm is null then select nullif(name,'') into nm from hx_accounts where id=a; end if;
  if nm is null then return jsonb_build_object('error','name'); end if;
  update hx_accounts set name=nm where id=a and coalesce(name,'')='';
  if exists(select 1 from hx_join_reqs where account_id=a and household_id=l.household_id and status='wait') then
    update hx_join_reqs set name=nm, days=l.days, created_at=now() where account_id=a and household_id=l.household_id and status='wait';
  else
    if (select count(*) from hx_join_reqs where account_id=a and created_at>now()-interval '1 day') >= 10 then return jsonb_build_object('error','busy'); end if;
    if (select count(*) from hx_join_reqs where household_id=l.household_id and status='wait') >= 50 then return jsonb_build_object('error','busy'); end if;
    insert into hx_join_reqs(household_id,account_id,name,days) values(l.household_id,a,nm,l.days);
  end if;
  return jsonb_build_object('ok',true,'home_name',hx_home_nm(l.household_id));
end $$;

-- the Homes this account is waiting for
create or replace function hx_join_mine(p_acc text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare a uuid;
begin
  a := hx_acc_sess(p_acc);
  return jsonb_build_object('wait',coalesce((select jsonb_agg(jsonb_build_object('home_name',hx_home_nm(r.household_id)) order by r.created_at)
    from hx_join_reqs r where r.account_id=a and r.status='wait' and r.created_at>now()-interval '30 days'),'[]'::jsonb));
end $$;

create or replace function hx_join_list(p_token text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare s record;
begin
  select * into s from hx_sess(p_token);
  if not hx_is_head(s.hid,s.mid) then return jsonb_build_object('reqs','[]'::jsonb); end if;
  return jsonb_build_object('reqs',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'name',r.name,'days',r.days,'at',r.created_at) order by r.created_at)
    from hx_join_reqs r where r.household_id=s.hid and r.status='wait' and r.created_at>now()-interval '30 days'),'[]'::jsonb));
end $$;

-- Allow: the head's phone has already made the member (p_member) the normal way; this ties it to the asking account.
create or replace function hx_join_allow(p_token text, p_id uuid, p_member text, p_days int) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record; r hx_join_reqs; d int := greatest(0,least(coalesce(p_days,0),365)); ph text;
begin
  select * into s from hx_sess(p_token);
  if not hx_is_head(s.hid,s.mid) then return jsonb_build_object('error','head'); end if;
  select * into r from hx_join_reqs where id=p_id and household_id=s.hid for update;
  if r.id is null or r.status<>'wait' then return jsonb_build_object('error','none'); end if;
  if p_member is null or p_member=s.mid or not exists(select 1 from hx_members where household_id=s.hid and id=p_member) then return jsonb_build_object('error','member'); end if;
  if exists(select 1 from hx_acc_members where household_id=s.hid and member_id=p_member and account_id<>r.account_id) then return jsonb_build_object('error','member'); end if;
  delete from hx_acc_members where account_id=r.account_id and household_id=s.hid;
  insert into hx_acc_members(account_id,household_id,member_id,until)
    values(r.account_id,s.hid,p_member,case when d>0 then now()+make_interval(days=>d) else null end);
  select pin_hash into ph from hx_accounts where id=r.account_id;
  update hx_members set pin_hash=ph, fails=0, lock_lvl=0, locked_until=null where household_id=s.hid and id=p_member;
  update hx_join_reqs set status='ok', decided_at=now(), decided_by=s.mid, member_id=p_member, days=d where id=r.id;
  return jsonb_build_object('ok',true);
end $$;

create or replace function hx_join_no(p_token text, p_id uuid) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare s record;
begin
  select * into s from hx_sess(p_token);
  if not hx_is_head(s.hid,s.mid) then return jsonb_build_object('error','head'); end if;
  update hx_join_reqs set status='no', decided_at=now(), decided_by=s.mid where id=p_id and household_id=s.hid and status='wait';
  return jsonb_build_object('ok',true);
end $$;

-- end one person's entry to one Home. Their old entries stay in the Home; only the door closes.
create or replace function hx_acc_close(p_hid uuid, p_mid text) returns void
language plpgsql security definer set search_path to 'public','extensions' as $$
begin
  delete from hx_sessions where household_id=p_hid and member_id=p_mid;
  delete from hx_push_subs where household_id=p_hid and member_id=p_mid;
  update hx_members set pin_hash=extensions.crypt(encode(gen_random_bytes(12),'hex'), extensions.gen_salt('bf')), adm=false where household_id=p_hid and id=p_mid;
  update hx_docs set data=data||jsonb_build_object('gone',true), updated_at=clock_timestamp(), updated_by=p_mid
    where household_id=p_hid and col='people' and id=p_mid and not deleted;
  delete from hx_acc_members where household_id=p_hid and member_id=p_mid;
end $$;

create or replace function hx_acc_leave(p_acc text, p_code text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare a uuid; h hx_households; mid text;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(coalesce(p_code,''));
  if h.id is null then return jsonb_build_object('error','none'); end if;
  if h.personal_of is not null then return jsonb_build_object('error','personal'); end if;
  select member_id into mid from hx_acc_members where account_id=a and household_id=h.id;
  if mid is null then return jsonb_build_object('error','none'); end if;
  if coalesce((select adm from hx_members where household_id=h.id and id=mid),false)
     and not exists(select 1 from hx_members where household_id=h.id and adm and id<>mid) then
    return jsonb_build_object('error','head');
  end if;
  perform hx_acc_close(h.id,mid);
  return jsonb_build_object('ok',true,'homes',hx_acc_list(a));
end $$;

create or replace function hx_guest_sweep() returns int
language plpgsql security definer set search_path to 'public' as $$
declare r record; n int := 0;
begin
  for r in select household_id, member_id from hx_acc_members where until is not null and until < now() loop
    perform hx_acc_close(r.household_id, r.member_id); n := n+1;
  end loop;
  delete from hx_acc_members am where not exists(select 1 from hx_members m where m.household_id=am.household_id and m.id=am.member_id);
  return n;
end $$;

create or replace function hx_acc_list(p_account uuid) returns jsonb language sql security definer set search_path to 'public' as $$
  select coalesce(jsonb_agg(jsonb_build_object('code',h.code,'name',hx_home_nm(h.id),'member',am.member_id,'me',m.name,
      'personal',h.personal_of is not null,'until',am.until,'n',(select count(*) from hx_members x where x.household_id=h.id))
    order by (h.personal_of is not null) desc, am.added_at),'[]'::jsonb)
  from hx_acc_members am join hx_households h on h.id=am.household_id
  join hx_members m on m.household_id=am.household_id and m.id=am.member_id
  where am.account_id=p_account and (am.until is null or am.until>now()) $$;

revoke all on function hx_is_head(uuid,text), hx_home_nm(uuid), hx_acc_close(uuid,text), hx_guest_sweep(), hx_acc_list(uuid) from public, anon, authenticated;
grant execute on function hx_home_link(text,int), hx_join_peek(text), hx_join_ask(text,text,text), hx_join_mine(text), hx_join_list(text),
  hx_join_allow(text,uuid,text,int), hx_join_no(text,uuid), hx_acc_leave(text,text) to anon, authenticated;

-- open a Home: an entry whose days are over stays closed
create or replace function hx_acc_open(p_acc text, p_code text) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare a uuid; h hx_households; mid text; t text; m hx_members; u timestamptz;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(trim(coalesce(p_code,'')));
  if h.id is null then return jsonb_build_object('error','none'); end if;
  select member_id, until into mid, u from hx_acc_members where account_id=a and household_id=h.id;
  if mid is null then return jsonb_build_object('error','none'); end if;
  if u is not null and u < now() then perform hx_acc_close(h.id,mid); return jsonb_build_object('error','over'); end if;
  select * into m from hx_members where household_id=h.id and id=mid;
  if m.id is null then
    delete from hx_acc_members where account_id=a and household_id=h.id;
    return jsonb_build_object('error','gone');
  end if;
  t := encode(extensions.gen_random_bytes(24),'hex');
  delete from hx_sessions where household_id=h.id and member_id=mid;
  delete from hx_push_subs where household_id=h.id and member_id=mid;
  insert into hx_sessions(token,household_id,member_id) values(t,h.id,mid);
  return jsonb_build_object('token',t,'member',mid,'home',h.code,'home_name',hx_home_nm(h.id),'name',m.name);
end $$;

select cron.schedule('hx-guest-sweep','*/5 * * * *','select public.hx_guest_sweep()');
