-- 028 (Rimcy 23 Dec 2026): one account per mobile number, a private "My space", many Homes, switching without a new login.
-- Additive only: no existing table, function or row is changed. A member of a Home stays exactly what it was;
-- an account is just a key ring that remembers which members (in which Homes) belong to one phone number.
-- No OTP service yet: the account is opened with the number + the person's own PIN, once per phone.

alter table hx_households add column if not exists personal_of uuid;

create table if not exists hx_accounts(
  id uuid primary key default gen_random_uuid(),
  phone_hash text not null unique,
  pin_hash text not null,
  name text not null default '',
  created_at timestamptz not null default now(),
  fails int not null default 0,
  locked_until timestamptz
);
create table if not exists hx_acc_members(
  account_id uuid not null references hx_accounts(id) on delete cascade,
  household_id uuid not null,
  member_id text not null,
  added_at timestamptz not null default now(),
  primary key(household_id, member_id)
);
create index if not exists hx_acc_members_acc on hx_acc_members(account_id);
create table if not exists hx_acc_sessions(
  token text primary key,
  account_id uuid not null references hx_accounts(id) on delete cascade,
  created_at timestamptz not null default now(),
  last_seen timestamptz not null default now()
);
alter table hx_accounts enable row level security;
alter table hx_acc_members enable row level security;
alter table hx_acc_sessions enable row level security;
revoke all on hx_accounts, hx_acc_members, hx_acc_sessions from anon, authenticated;

create or replace function hx_acc_ph(p_phone text) returns text language sql immutable set search_path to 'public','extensions' as $$
  select case when length(right(regexp_replace(coalesce(p_phone,''),'\D','','g'),10))=10
    then encode(extensions.digest('hxacc:'||right(regexp_replace(p_phone,'\D','','g'),10),'sha256'),'hex') else null end $$;

create or replace function hx_acc_pin_ok(p_pin text) returns boolean language sql immutable as $$
  select coalesce(p_pin,'') ~ '^\d{4}$' and p_pin not in ('1234','0000','1111','2222','3333','4444','5555','6666','7777','8888','9999','4321','1212') $$;

create or replace function hx_acc_sess(p_acc text) returns uuid language plpgsql security definer set search_path to 'public' as $$
declare a uuid;
begin
  select account_id into a from hx_acc_sessions where token=p_acc and last_seen > now() - interval '400 days';
  if a is null then raise exception 'account session expired'; end if;
  update hx_acc_sessions set last_seen=now() where token=p_acc and last_seen < now() - interval '1 hour';
  return a;
end $$;

create or replace function hx_acc_code() returns text language plpgsql security definer set search_path to 'public' as $$
declare c text; tries int := 0;
begin
  loop
    c := (select string_agg(substr('ABCDEFGHJKMNPQRSTUVWXYZ23456789',1+floor(random()*31)::int,1),'') from generate_series(1,7));
    exit when not exists(select 1 from hx_households where code=c);
    tries := tries+1; if tries>10 then raise exception 'code gen failed'; end if;
  end loop;
  return c;
end $$;

-- makes a Home owned by this account; the account's person is member p1, a head, like hx_signup does
create or replace function hx_acc_mkhome(p_account uuid, p_name text, p_person text, p_personal boolean) returns uuid
language plpgsql security definer set search_path to 'public','extensions' as $$
declare h uuid; a hx_accounts;
begin
  select * into a from hx_accounts where id=p_account;
  insert into hx_households(name,code,country,personal_of) values(left(p_name,60),hx_acc_code(),'IN',case when p_personal then p_account end) returning id into h;
  insert into hx_members(household_id,id,name,fam,adm,pin_hash) values(h,'p1',left(coalesce(nullif(p_person,''),'Me'),40),true,true,a.pin_hash);
  insert into hx_docs(household_id,col,id,data,updated_by) values
    (h,'people','p1',jsonb_build_object('name',left(coalesce(nullif(p_person,''),'Me'),40),'fam',true,'adm',true),'p1'),
    (h,'prefs','region',jsonb_build_object('v','IN'),'p1');
  insert into hx_acc_members(account_id,household_id,member_id) values(p_account,h,'p1');
  return h;
end $$;

create or replace function hx_acc_list(p_account uuid) returns jsonb language sql security definer set search_path to 'public' as $$
  select coalesce(jsonb_agg(jsonb_build_object('code',h.code,'name',h.name,'member',am.member_id,'me',m.name,
      'personal',h.personal_of is not null,'n',(select count(*) from hx_members x where x.household_id=h.id))
    order by (h.personal_of is not null) desc, am.added_at),'[]'::jsonb)
  from hx_acc_members am join hx_households h on h.id=am.household_id
  join hx_members m on m.household_id=am.household_id and m.id=am.member_id
  where am.account_id=p_account $$;

-- A) someone already inside a Home (old user): tie this member to an account, once. PIN = the PIN they already use.
create or replace function hx_acc_link(p_token text, p_phone text) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record; ph text; a hx_accounts; m hx_members; cur uuid; t text;
begin
  select * into s from hx_sess(p_token);
  ph := hx_acc_ph(p_phone);
  if ph is null then return jsonb_build_object('error','phone'); end if;
  select * into m from hx_members where household_id=s.hid and id=s.mid;
  select account_id into cur from hx_acc_members where household_id=s.hid and member_id=s.mid;
  select * into a from hx_accounts where phone_hash=ph;
  if cur is not null and (a.id is null or a.id<>cur) then return jsonb_build_object('error','other'); end if;
  if a.id is null then
    if (select count(*) from hx_accounts where created_at > now()-interval '1 hour') >= 60 then return jsonb_build_object('error','busy'); end if;
    insert into hx_accounts(phone_hash,pin_hash,name) values(ph,m.pin_hash,m.name) returning * into a;
  elsif cur is null then
    -- the number already has an account: this phone must prove it with that account's PIN (hx_acc_login), not through here
    return jsonb_build_object('error','exists');
  end if;
  insert into hx_acc_members(account_id,household_id,member_id) values(a.id,s.hid,s.mid) on conflict do nothing;
  if not exists(select 1 from hx_households where personal_of=a.id) then perform hx_acc_mkhome(a.id,'My space',a.name,true); end if;
  t := encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_acc_sessions(token,account_id) values(t,a.id);
  return jsonb_build_object('acc',t,'homes',hx_acc_list(a.id));
end $$;

-- B) number + PIN on a new phone, or a brand-new person: opens the account, or makes it with a private My space
create or replace function hx_acc_enter(p_phone text, p_pin text, p_name text) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare ph text; a hx_accounts; t text; nf int; isnew boolean := false;
begin
  ph := hx_acc_ph(p_phone);
  if ph is null then return jsonb_build_object('error','phone'); end if;
  if coalesce(p_pin,'') !~ '^\d{4}$' then return jsonb_build_object('error','pin'); end if;
  select * into a from hx_accounts where phone_hash=ph for update;
  if a.id is null then
    if not hx_acc_pin_ok(p_pin) then return jsonb_build_object('error','easy'); end if;
    if (select count(*) from hx_accounts where created_at > now()-interval '1 hour') >= 60 then return jsonb_build_object('error','busy'); end if;
    insert into hx_accounts(phone_hash,pin_hash,name) values(ph,extensions.crypt(p_pin,extensions.gen_salt('bf')),left(coalesce(nullif(trim(p_name),''),'Me'),40)) returning * into a;
    perform hx_acc_mkhome(a.id,'My space',a.name,true);
    isnew := true;
  else
    if a.locked_until is not null and a.locked_until > now() then return jsonb_build_object('error','lock'); end if;
    if a.pin_hash <> extensions.crypt(p_pin, a.pin_hash) then
      nf := a.fails+1;
      update hx_accounts set fails=case when nf>=5 then 0 else nf end, locked_until=case when nf>=5 then now()+interval '15 minutes' else locked_until end where id=a.id;
      return jsonb_build_object('error','pin');
    end if;
    update hx_accounts set fails=0, locked_until=null where id=a.id;
  end if;
  t := encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_acc_sessions(token,account_id) values(t,a.id);
  return jsonb_build_object('acc',t,'new',isnew,'homes',hx_acc_list(a.id));
end $$;

create or replace function hx_acc_homes(p_acc text) returns jsonb language plpgsql security definer set search_path to 'public' as $$
begin return jsonb_build_object('homes',hx_acc_list(hx_acc_sess(p_acc))); end $$;

-- open one of my Homes: gives a normal Home session for my member there, so the app inside works exactly as before
create or replace function hx_acc_open(p_acc text, p_code text) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare a uuid; h hx_households; mid text; t text; m hx_members;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(trim(coalesce(p_code,'')));
  if h.id is null then return jsonb_build_object('error','none'); end if;
  select member_id into mid from hx_acc_members where account_id=a and household_id=h.id;
  if mid is null then return jsonb_build_object('error','none'); end if;
  select * into m from hx_members where household_id=h.id and id=mid;
  if m.id is null then
    delete from hx_acc_members where account_id=a and household_id=h.id;
    return jsonb_build_object('error','gone');
  end if;
  t := encode(extensions.gen_random_bytes(24),'hex');
  delete from hx_sessions where household_id=h.id and member_id=mid;
  delete from hx_push_subs where household_id=h.id and member_id=mid;
  insert into hx_sessions(token,household_id,member_id) values(t,h.id,mid);
  return jsonb_build_object('token',t,'member',mid,'home',h.code,'home_name',h.name,'name',m.name);
end $$;

create or replace function hx_acc_newhome(p_acc text, p_name text) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare a uuid; acc hx_accounts; h uuid; nm text;
begin
  a := hx_acc_sess(p_acc);
  nm := left(trim(coalesce(p_name,'')),60);
  if nm='' then return jsonb_build_object('error','name'); end if;
  if (select count(*) from hx_acc_members where account_id=a) >= 12 then return jsonb_build_object('error','max'); end if;
  if (select count(*) from hx_households where created_at > now()-interval '1 hour') >= 30 then return jsonb_build_object('error','busy'); end if;
  select * into acc from hx_accounts where id=a;
  h := hx_acc_mkhome(a,nm,acc.name,false);
  return jsonb_build_object('home',(select code from hx_households where id=h),'homes',hx_acc_list(a));
end $$;

create or replace function hx_acc_out(p_acc text) returns void language sql security definer set search_path to 'public' as $$
  delete from hx_acc_sessions where token=p_acc $$;

revoke all on function hx_acc_sess(text), hx_acc_code(), hx_acc_mkhome(uuid,text,text,boolean), hx_acc_list(uuid) from public, anon, authenticated;
grant execute on function hx_acc_link(text,text), hx_acc_enter(text,text,text), hx_acc_homes(text), hx_acc_open(text,text), hx_acc_newhome(text,text), hx_acc_out(text) to anon, authenticated;
