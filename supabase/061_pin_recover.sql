-- 061 (1 Jan 2027): way back from a forgotten PIN (a trusted person or a paper code), and signing out a lost phone from any device.
-- Additive only: new tables, one new empty column, new functions. No existing function or row is changed by running this file.

alter table hx_acc_sessions add column if not exists dev text;

-- who helps, and / or the paper code. One row per account.
create table if not exists hx_rec(
  account_id uuid primary key references hx_accounts(id) on delete cascade,
  helper_acc uuid references hx_accounts(id) on delete set null,
  helper_name text not null default '', helper_at timestamptz,
  code_hash text, code_at timestamptz,
  fails int not null default 0, lock_lvl int not null default 0, locked_until timestamptz,
  tried_at timestamptz,
  updated_at timestamptz not null default now()
);
-- one request to come back. The ticket is known only to the phone that asked; only its hash is kept.
create table if not exists hx_rec_req(
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references hx_accounts(id) on delete cascade,
  helper_acc uuid references hx_accounts(id) on delete cascade,
  kind text not null check (kind in ('app','place')),
  ticket text not null unique,
  num int, choices int[],
  known boolean not null default false,
  status text not null default 'wait' check (status in ('wait','ok','no','used','old')),
  created_at timestamptz not null default now(), decided_at timestamptz
);
create index if not exists hx_rec_req_helper on hx_rec_req(helper_acc) where status='wait';
create index if not exists hx_rec_req_acc on hx_rec_req(account_id, created_at);
-- phones that were signed out from afar: so that such a phone clears itself. Hashes only.
create table if not exists hx_acc_killed(tok text primary key, at timestamptz not null default now());
alter table hx_rec enable row level security;
alter table hx_rec_req enable row level security;
alter table hx_acc_killed enable row level security;
revoke all on hx_rec, hx_rec_req, hx_acc_killed from anon, authenticated;

create or replace function hx_rec_h(t text) returns text language sql immutable set search_path to 'public','extensions' as $$
  select encode(extensions.digest('hxrec:'||coalesce(t,''),'sha256'),'hex') $$;
-- a number that is not guessable from outside
create or replace function hx_rec_rnd(n int) returns int language sql volatile set search_path to 'public','extensions' as $$
  select (('x'||encode(extensions.gen_random_bytes(4),'hex'))::bit(32)::bigint % n)::int $$;

-- the person's own PIN, with the same growing lock as hx_acc_enter. null = right
create or replace function hx_rec_pin(p_account uuid, p_pin text) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare a hx_accounts; nf int;
begin
  select * into a from hx_accounts where id=p_account for update;
  if a.locked_until is not null and a.locked_until > now() then return jsonb_build_object('error','lock','mins',ceil(extract(epoch from a.locked_until-now())/60)::int); end if;
  -- older versions changed the PIN in Settings only inside one home, so that PIN of the same person is right too
  if a.pin_hash <> extensions.crypt(coalesce(p_pin,''), a.pin_hash) and not exists(
      select 1 from hx_acc_members x join hx_members m on m.household_id=x.household_id and m.id=x.member_id
      where x.account_id=a.id and case when m.pin_hash like '$2%' and m.pin_hash<>a.pin_hash and length(coalesce(p_pin,''))=4 then m.pin_hash=extensions.crypt(p_pin, m.pin_hash) else false end) then
    nf := a.fails+1;
    update hx_accounts set fails=case when nf>=5 then 0 else nf end, lock_lvl=case when nf>=5 then lock_lvl+1 else lock_lvl end,
      locked_until=case when nf>=5 then now()+case when a.lock_lvl<=0 then interval '15 minutes' when a.lock_lvl=1 then interval '1 hour' when a.lock_lvl=2 then interval '4 hours' else interval '12 hours' end else locked_until end where id=a.id;
    return jsonb_build_object('error','pin');
  end if;
  update hx_accounts set fails=0, lock_lvl=0, locked_until=null where id=a.id;
  return null;
end $$;

-- what is chosen, and whether somebody tried
create or replace function hx_rec_get(p_acc text) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare a uuid; r hx_rec;
begin
  a := hx_acc_sess(p_acc);
  select * into r from hx_rec where account_id=a;
  return jsonb_build_object('name',case when r.helper_acc is not null then r.helper_name end,'code',r.code_hash is not null,'tried',r.tried_at);
end $$;
create or replace function hx_rec_seen(p_acc text) returns void language plpgsql security definer set search_path to 'public' as $$
declare a uuid;
begin a := hx_acc_sess(p_acc); update hx_rec set tried_at=null where account_id=a; end $$;

-- people of my groups who have HomeZy on their own number: they can help. The phone number is the one the group already sees.
create or replace function hx_rec_people(p_acc text) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare a uuid;
begin
  a := hx_acc_sess(p_acc);
  return coalesce((select jsonb_agg(jsonb_build_object('code',code,'member',mid,'name',name,'ph',ph) order by name) from (
    select distinct on (o.account_id) h.code, m.id mid, m.name, (select d.data->>'phone' from hx_docs d where d.household_id=h.id and d.col='people' and d.id=m.id) ph
    from hx_acc_members me join hx_households h on h.id=me.household_id and h.gone_at is null and h.personal_of is null
      join hx_acc_members o on o.household_id=h.id and o.account_id<>a and (o.until is null or o.until>now())
      join hx_members m on m.household_id=h.id and m.id=o.member_id
    where me.account_id=a and (me.until is null or me.until>now()) order by o.account_id, h.created_at) q),'[]'::jsonb);
end $$;
-- changing the own PIN: one PIN for the number and for every home of the person. Needs the old one.
create or replace function hx_acc_setpin(p_acc text, p_old text, p_new text) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare a uuid; e jsonb; h text;
begin
  a := hx_acc_sess(p_acc);
  if not hx_acc_pin_ok(p_new) then return jsonb_build_object('error','new'); end if;
  e := hx_rec_pin(a,p_old); if e is not null then return e; end if;
  h := extensions.crypt(p_new,extensions.gen_salt('bf'));
  update hx_accounts set pin_hash=h where id=a;
  update hx_members m set pin_hash=h from hx_acc_members x where x.account_id=a and m.household_id=x.household_id and m.id=x.member_id;
  return jsonb_build_object('ok',true);
end $$;

-- choose the person: someone from a shared group (code + member), or a mobile number. Needs the own PIN.
create or replace function hx_rec_set(p_acc text, p_pin text, p_code text, p_member text, p_phone text, p_name text) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare a uuid; e jsonb; x uuid; nm text; hh uuid;
begin
  a := hx_acc_sess(p_acc);
  e := hx_rec_pin(a,p_pin); if e is not null then return e; end if;
  if coalesce(p_phone,'')<>'' then
    select id into x from hx_accounts where phone_hash=hx_acc_ph(p_phone);
    nm := trim(coalesce(p_name,''));
  else
    select h.id into hh from hx_households h join hx_acc_members me on me.household_id=h.id and me.account_id=a
      where h.code=upper(trim(coalesce(p_code,''))) and h.gone_at is null and h.personal_of is null and (me.until is null or me.until>now());
    select am.account_id, m.name into x, nm from hx_acc_members am join hx_members m on m.household_id=am.household_id and m.id=am.member_id
      where am.household_id=hh and am.member_id=p_member;
  end if;
  if x is null then return jsonb_build_object('error','noacc'); end if;
  if x=a then return jsonb_build_object('error','self'); end if;
  insert into hx_rec(account_id,helper_acc,helper_name,helper_at) values(a,x,left(coalesce(nullif(nm,''),(select name from hx_accounts where id=x)),40),now())
    on conflict(account_id) do update set helper_at=case when hx_rec.helper_acc=excluded.helper_acc then hx_rec.helper_at else now() end, helper_acc=excluded.helper_acc, helper_name=excluded.helper_name, updated_at=now();
  update hx_rec_req set status='old' where account_id=a and status in ('wait','ok');
  return jsonb_build_object('ok',true,'name',(select helper_name from hx_rec where account_id=a));
end $$;

-- a paper code of 6 numbers, shown once. A new one ends the old one.
create or replace function hx_rec_paper(p_acc text, p_pin text) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare a uuid; e jsonb; c text;
begin
  a := hx_acc_sess(p_acc);
  e := hx_rec_pin(a,p_pin); if e is not null then return e; end if;
  c := lpad(hx_rec_rnd(1000000)::text,6,'0');
  insert into hx_rec(account_id,code_hash,code_at) values(a,extensions.crypt(c,extensions.gen_salt('bf')),now())
    on conflict(account_id) do update set code_hash=excluded.code_hash, code_at=now(), fails=0, lock_lvl=0, locked_until=null, updated_at=now();
  return jsonb_build_object('ok',true,'code',c);
end $$;

-- which account is asking: 'app' = by mobile number, 'place' (Where kept) = only from inside, with the own PIN
create or replace function hx_rec_who(p_acc text, p_phone text, p_kind text) returns uuid language plpgsql security definer set search_path to 'public' as $$
begin
  if p_kind='place' then return hx_acc_sess(p_acc); end if;
  return (select id from hx_accounts where phone_hash=hx_acc_ph(p_phone));
end $$;

-- "Forgot PIN?": ask the person. The name is told only to a phone that already belongs to the account.
create or replace function hx_rec_start(p_acc text, p_phone text, p_kind text, p_pin text) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare a uuid; r hx_rec; t text; n int; b int; c int; kn boolean; e jsonb; ch int[];
begin
  if coalesce(p_kind,'') not in ('app','place') then return jsonb_build_object('error','kind'); end if;
  a := hx_rec_who(p_acc,p_phone,p_kind);
  if a is null then return jsonb_build_object('error','nohelp'); end if;
  if p_kind='place' then e := hx_rec_pin(a,p_pin); if e is not null then return e; end if; end if;
  perform 1 from hx_accounts where id=a for update;
  kn := exists(select 1 from hx_acc_sessions where token=p_acc and account_id=a);
  select * into r from hx_rec where account_id=a;
  if r.helper_acc is null then return jsonb_build_object('error','nohelp'); end if;
  -- Where kept has its own lock: a person or code chosen only just now (by someone who knows the app PIN) cannot open it for a day
  if p_kind='place' and r.helper_at>now()-interval '1 day' then return jsonb_build_object('error','soon','hours',ceil(extract(epoch from r.helper_at+interval '1 day'-now())/3600)::int); end if;
  -- strangers and the person's own phone are counted apart, so a stranger cannot use up the person's tries
  if (select count(*) from hx_rec_req q where q.account_id=a and q.known=kn and q.created_at>now()-interval '1 day') >= 5 then return jsonb_build_object('error','busy'); end if;
  update hx_rec_req set status='old' where account_id=a and known=kn and status='wait';
  n := 10+hx_rec_rnd(90);
  loop b := 10+hx_rec_rnd(90); exit when b<>n; end loop;
  loop c := 10+hx_rec_rnd(90); exit when c<>n and c<>b; end loop;
  ch := case hx_rec_rnd(3) when 0 then array[n,b,c] when 1 then array[b,n,c] else array[b,c,n] end;
  t := encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_rec_req(account_id,helper_acc,kind,ticket,num,choices,known) values(a,r.helper_acc,p_kind,hx_rec_h(t),n,ch,kn);
  return jsonb_build_object('ticket',t,'num',n,'name',case when kn then r.helper_name end,
    -- the number to call, only on the person's own phone and only if a shared group already shows it
    'ph',case when kn then (select nullif(d.data->>'phone','') from hx_acc_members me join hx_acc_members o on o.household_id=me.household_id and o.account_id=r.helper_acc
      join hx_docs d on d.household_id=o.household_id and d.col='people' and d.id=o.member_id where me.account_id=a and nullif(d.data->>'phone','') is not null limit 1) end);
end $$;

-- the paper code instead of a person
create or replace function hx_rec_usecode(p_acc text, p_phone text, p_kind text, p_pin text, p_code text) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare a uuid; r hx_rec; t text; nf int; e jsonb;
begin
  if coalesce(p_kind,'') not in ('app','place') then return jsonb_build_object('error','kind'); end if;
  a := hx_rec_who(p_acc,p_phone,p_kind);
  if a is null then return jsonb_build_object('error','code'); end if;
  if p_kind='place' then e := hx_rec_pin(a,p_pin); if e is not null then return e; end if; end if;
  select * into r from hx_rec where account_id=a for update;
  if r.code_hash is null then return jsonb_build_object('error','code'); end if;
  -- Where kept has its own lock: a person or code chosen only just now (by someone who knows the app PIN) cannot open it for a day
  if p_kind='place' and r.code_at>now()-interval '1 day' then return jsonb_build_object('error','soon','hours',ceil(extract(epoch from r.code_at+interval '1 day'-now())/3600)::int); end if;
  if r.locked_until is not null and r.locked_until>now() then return jsonb_build_object('error','lock','mins',ceil(extract(epoch from r.locked_until-now())/60)::int); end if;
  if r.code_hash <> extensions.crypt(regexp_replace(coalesce(p_code,''),'\D','','g'), r.code_hash) then
    nf := r.fails+1;
    update hx_rec set tried_at=now(), fails=case when nf>=5 then 0 else nf end, lock_lvl=case when nf>=5 then lock_lvl+1 else lock_lvl end,
      locked_until=case when nf>=5 then now()+case when r.lock_lvl<=0 then interval '15 minutes' when r.lock_lvl=1 then interval '1 hour' when r.lock_lvl=2 then interval '4 hours' else interval '12 hours' end else locked_until end where account_id=a;
    return jsonb_build_object('error','code');
  end if;
  update hx_rec set code_hash=null, fails=0, lock_lvl=0, locked_until=null where account_id=a;
  t := encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_rec_req(account_id,kind,ticket,status,decided_at) values(a,p_kind,hx_rec_h(t),'ok',now());
  return jsonb_build_object('ticket',t,'ok',true);
end $$;

-- the helper's phone: is somebody asking me? The right number is not told.
create or replace function hx_rec_asks(p_acc text) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare a uuid;
begin
  a := hx_acc_sess(p_acc);
  return coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'name',(select coalesce(
        (select m.name from hx_acc_members x join hx_acc_members y on y.household_id=x.household_id and y.account_id=a join hx_members m on m.household_id=x.household_id and m.id=x.member_id where x.account_id=q.account_id limit 1), c.name)),
      'kind',q.kind,'nums',to_jsonb(q.choices)) order by q.created_at desc)
    from hx_rec_req q join hx_accounts c on c.id=q.account_id where q.helper_acc=a and q.status='wait' and q.created_at>now()-interval '15 minutes'),'[]'::jsonb);
end $$;
-- p_num = the number heard on the phone; 0 = it is not that person. One try only.
create or replace function hx_rec_say(p_acc text, p_id uuid, p_num int) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare a uuid; q hx_rec_req;
begin
  a := hx_acc_sess(p_acc);
  select * into q from hx_rec_req where id=p_id and helper_acc=a and status='wait' and created_at>now()-interval '15 minutes' for update;
  if q.id is null then return jsonb_build_object('error','old'); end if;
  if p_num=q.num then update hx_rec_req set status='ok', decided_at=now() where id=q.id; return jsonb_build_object('ok',true); end if;
  update hx_rec_req set status='no', decided_at=now() where id=q.id;
  update hx_rec set tried_at=now() where account_id=q.account_id;
  return jsonb_build_object('ok',false);
end $$;
create or replace function hx_rec_poll(p_ticket text) returns jsonb language sql security definer set search_path to 'public','extensions' as $$
  select jsonb_build_object('status',coalesce((select case when status='wait' and created_at<now()-interval '15 minutes' then 'old' when status='ok' and decided_at<now()-interval '30 minutes' then 'old' else status end from hx_rec_req where ticket=hx_rec_h(p_ticket)),'old')) $$;

-- signs out every phone of the account except the one that asks
create or replace function hx_acc_kill(p_account uuid, p_acc text, p_token text) returns int language plpgsql security definer set search_path to 'public','extensions' as $$
declare n int;
begin
  insert into hx_acc_killed(tok) select hx_rec_h(token) from hx_acc_sessions where account_id=p_account and token is distinct from p_acc on conflict do nothing;
  delete from hx_acc_sessions where account_id=p_account and token is distinct from p_acc;
  get diagnostics n = row_count;
  delete from hx_push_subs p using hx_acc_members m where m.account_id=p_account and p.household_id=m.household_id and p.member_id=m.member_id
    and not exists(select 1 from hx_sessions s where s.token=p_token and s.household_id=p.household_id and s.member_id=p.member_id);
  delete from hx_sessions s using hx_acc_members m where m.account_id=p_account and s.household_id=m.household_id and s.member_id=m.member_id and s.token is distinct from p_token;
  delete from hx_acc_killed where at < now()-interval '400 days';
  return n;
end $$;

-- the new PIN. Needs a ticket that was said yes to. All other phones are signed out; nothing that was saved is touched.
create or replace function hx_rec_newpin(p_ticket text, p_pin text, p_acc text) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare q hx_rec_req; t text; h text;
begin
  if not hx_acc_pin_ok(p_pin) then return jsonb_build_object('error','pin'); end if;
  select * into q from hx_rec_req where ticket=hx_rec_h(p_ticket) and kind='app' and status='ok' and decided_at>now()-interval '30 minutes' for update;
  if q.id is null then return jsonb_build_object('error','old'); end if;
  update hx_rec_req set status='used' where id=q.id;
  update hx_rec_req set status='old' where account_id=q.account_id and status in ('wait','ok');
  h := extensions.crypt(p_pin,extensions.gen_salt('bf'));
  update hx_accounts set pin_hash=h, fails=0, lock_lvl=0, locked_until=null where id=q.account_id;
  update hx_members m set pin_hash=h, fails=0, lock_lvl=0, locked_until=null from hx_acc_members x where x.account_id=q.account_id and m.household_id=x.household_id and m.id=x.member_id;
  perform hx_acc_kill(q.account_id,null,null);
  update hx_rec set tried_at=null where account_id=q.account_id;
  t := encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_acc_sessions(token,account_id) values(t,q.account_id);
  return jsonb_build_object('acc',t,'homes',hx_acc_list(q.account_id));
end $$;
-- Where kept: its PIN lives with the person's own settings, so the phone makes the new one; the ticket works once
create or replace function hx_rec_done(p_acc text, p_ticket text) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare a uuid; n int;
begin
  a := hx_acc_sess(p_acc);
  update hx_rec_req set status='used' where ticket=hx_rec_h(p_ticket) and account_id=a and kind='place' and status='ok' and decided_at>now()-interval '30 minutes';
  get diagnostics n = row_count;
  return jsonb_build_object('ok',n=1);
end $$;

-- my phones
create or replace function hx_acc_dev(p_acc text, p_dev text) returns void language plpgsql security definer set search_path to 'public' as $$
begin perform hx_acc_sess(p_acc); update hx_acc_sessions set dev=left(regexp_replace(coalesce(p_dev,''),'[^a-z]','','g'),12) where token=p_acc; end $$;
create or replace function hx_acc_devs(p_acc text) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare a uuid;
begin
  a := hx_acc_sess(p_acc);
  return coalesce((select jsonb_agg(jsonb_build_object('me',token=p_acc,'dev',dev,'at',last_seen) order by (token=p_acc) desc, last_seen desc) from hx_acc_sessions where account_id=a and last_seen>now()-interval '400 days'),'[]'::jsonb);
end $$;
-- "Lost my phone". The PIN is asked, unless it was typed on this device in the last half hour (just signed in on a laptop).
create or replace function hx_acc_outall(p_acc text, p_token text, p_pin text) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare a uuid; e jsonb;
begin
  a := hx_acc_sess(p_acc);
  if coalesce(p_pin,'')='' then
    if not exists(select 1 from hx_acc_sessions where token=p_acc and created_at>now()-interval '30 minutes') then return jsonb_build_object('error','ask'); end if;
  else e := hx_rec_pin(a,p_pin); if e is not null then return e; end if; end if;
  return jsonb_build_object('ok',true,'n',hx_acc_kill(a,p_acc,p_token));
end $$;
create or replace function hx_acc_waskilled(p_acc text) returns boolean language sql security definer set search_path to 'public','extensions' as $$
  select exists(select 1 from hx_acc_killed where tok=hx_rec_h(p_acc)) $$;

revoke all on function hx_rec_h(text), hx_rec_rnd(int), hx_rec_pin(uuid,text), hx_rec_who(text,text,text), hx_acc_kill(uuid,text,text) from public, anon, authenticated;
revoke all on function hx_rec_get(text), hx_rec_seen(text), hx_rec_set(text,text,text,text,text,text), hx_rec_paper(text,text), hx_rec_start(text,text,text,text), hx_rec_usecode(text,text,text,text,text), hx_rec_asks(text), hx_rec_say(text,uuid,int), hx_rec_poll(text), hx_rec_newpin(text,text,text), hx_rec_done(text,text), hx_acc_dev(text,text), hx_acc_devs(text), hx_acc_outall(text,text,text), hx_rec_people(text), hx_acc_setpin(text,text,text), hx_acc_waskilled(text) from public;
grant execute on function hx_rec_get(text), hx_rec_seen(text), hx_rec_set(text,text,text,text,text,text), hx_rec_paper(text,text), hx_rec_start(text,text,text,text), hx_rec_usecode(text,text,text,text,text), hx_rec_asks(text), hx_rec_say(text,uuid,int), hx_rec_poll(text), hx_rec_newpin(text,text,text), hx_rec_done(text,text), hx_acc_dev(text,text), hx_acc_devs(text), hx_acc_outall(text,text,text), hx_rec_people(text), hx_acc_setpin(text,text,text), hx_acc_waskilled(text) to anon, authenticated;
