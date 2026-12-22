-- 027: Family link. A head adds several members (name + WhatsApp number) and sends ONE link.
-- Each person opens it, types their own mobile number and chooses a 4-digit PIN.
-- Only numbers the head added can enter, each number once, link ends after 7 days, 10 wrong numbers close it.
-- Phone numbers are stored only as a hash. Nothing here changes existing members' data.
create table if not exists public.hx_famlinks(
  key_hash text primary key,
  household_id uuid not null references public.hx_households(id) on delete cascade,
  made_by text not null,
  made_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '7 days',
  fails int not null default 0
);
create table if not exists public.hx_famlink_people(
  key_hash text not null references public.hx_famlinks(key_hash) on delete cascade,
  member_id text not null,
  phone_hash text not null,
  used_at timestamptz,
  primary key(key_hash, member_id)
);
create index if not exists hx_famlinks_home on public.hx_famlinks(household_id);
alter table public.hx_famlinks enable row level security;
alter table public.hx_famlink_people enable row level security;
revoke all on public.hx_famlinks from public, anon, authenticated;
revoke all on public.hx_famlink_people from public, anon, authenticated;

create or replace function public.hx_famlink_make(p_token text, p_people jsonb)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare s record; me hx_members; k text; kh text; e jsonb; ph text; mid text; n int := 0; hc text;
begin
  select * into s from hx_sess(p_token);
  if s.hid is null then return jsonb_build_object('error','login'); end if;
  select * into me from hx_members where household_id=s.hid and id=s.mid;
  if not (coalesce(me.adm,false) or (coalesce(me.fam,false) and not exists(select 1 from hx_members where household_id=s.hid and adm))) then
    return jsonb_build_object('error','head');
  end if;
  if jsonb_typeof(p_people) <> 'array' or jsonb_array_length(p_people) < 1 or jsonb_array_length(p_people) > 10 then
    return jsonb_build_object('error','people');
  end if;
  delete from hx_famlinks where household_id=s.hid and expires_at < now();
  if (select count(*) from hx_famlinks where household_id=s.hid and made_at > now() - interval '1 day') >= 20 then
    return jsonb_build_object('error','many');
  end if;
  k := encode(extensions.gen_random_bytes(15),'hex');
  kh := encode(extensions.digest(k,'sha256'),'hex');
  insert into hx_famlinks(key_hash,household_id,made_by) values(kh,s.hid,s.mid);
  for e in select * from jsonb_array_elements(p_people) loop
    mid := e->>'member';
    ph := right(regexp_replace(coalesce(e->>'phone',''),'\D','','g'),10);
    if mid is null or mid = s.mid or length(ph) <> 10 then continue; end if;
    if not exists(select 1 from hx_members where household_id=s.hid and id=mid) then continue; end if;
    delete from hx_famlink_people p using hx_famlinks l
      where p.key_hash=l.key_hash and l.household_id=s.hid and p.member_id=mid and p.used_at is null;
    insert into hx_famlink_people(key_hash,member_id,phone_hash)
      values(kh,mid,encode(extensions.digest(kh||ph,'sha256'),'hex'))
      on conflict (key_hash,member_id) do update set phone_hash=excluded.phone_hash, used_at=null;
    n := n + 1;
  end loop;
  if n = 0 then
    delete from hx_famlinks where key_hash=kh;
    return jsonb_build_object('error','people');
  end if;
  select code into hc from hx_households where id=s.hid;
  return jsonb_build_object('key',k,'home',hc,'days',7,'count',n);
end $$;

create or replace function public.hx_famlink_peek(p_key text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare l hx_famlinks; h hx_households;
begin
  select * into l from hx_famlinks where key_hash=encode(extensions.digest(coalesce(p_key,''),'sha256'),'hex');
  if l.key_hash is null then return jsonb_build_object('error','none'); end if;
  if l.expires_at < now() or l.fails >= 10 then return jsonb_build_object('error','old'); end if;
  select * into h from hx_households where id=l.household_id;
  return jsonb_build_object('home',h.code,'home_name',h.name);
end $$;

create or replace function public.hx_famlink_join(p_key text, p_phone text, p_pin text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare l hx_famlinks; h hx_households; m hx_members; p hx_famlink_people; ph text; t text;
begin
  select * into l from hx_famlinks where key_hash=encode(extensions.digest(coalesce(p_key,''),'sha256'),'hex') for update;
  if l.key_hash is null then return jsonb_build_object('error','none'); end if;
  if l.expires_at < now() or l.fails >= 10 then return jsonb_build_object('error','old'); end if;
  if coalesce(p_pin,'') !~ '^\d{4}$' or p_pin in ('1234','0000','1111','2222','3333','4444','5555','6666','7777','8888','9999','4321','1212') then
    return jsonb_build_object('error','pin');
  end if;
  ph := right(regexp_replace(coalesce(p_phone,''),'\D','','g'),10);
  select * into p from hx_famlink_people where key_hash=l.key_hash and used_at is null
    and phone_hash=encode(extensions.digest(l.key_hash||ph,'sha256'),'hex') limit 1;
  if p.member_id is null or length(ph) <> 10 then
    update hx_famlinks set fails=fails+1 where key_hash=l.key_hash;
    return jsonb_build_object('error','phone','left',greatest(0,9-l.fails));
  end if;
  select * into m from hx_members where household_id=l.household_id and id=p.member_id;
  if m.id is null then return jsonb_build_object('error','none'); end if;
  select * into h from hx_households where id=l.household_id;
  update hx_famlink_people set used_at=now() where key_hash=l.key_hash and member_id=p.member_id;
  update hx_members set pin_hash=extensions.crypt(p_pin, extensions.gen_salt('bf')), fails=0, lock_lvl=0, locked_until=null
    where household_id=l.household_id and id=p.member_id;
  t := encode(extensions.gen_random_bytes(24),'hex');
  delete from hx_sessions where household_id=l.household_id and member_id=p.member_id;
  delete from hx_push_subs where household_id=l.household_id and member_id=p.member_id;
  insert into hx_sessions(token,household_id,member_id) values(t,l.household_id,p.member_id);
  return jsonb_build_object('token',t,'member',p.member_id,'home',h.code,'home_name',h.name,'name',m.name);
end $$;

create or replace function public.hx_famlink_list(p_token text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare s record; me hx_members;
begin
  select * into s from hx_sess(p_token);
  if s.hid is null then return jsonb_build_object('error','login'); end if;
  select * into me from hx_members where household_id=s.hid and id=s.mid;
  if not (coalesce(me.adm,false) or (coalesce(me.fam,false) and not exists(select 1 from hx_members where household_id=s.hid and adm))) then
    return jsonb_build_object('error','head');
  end if;
  return jsonb_build_object('people', coalesce((select jsonb_agg(jsonb_build_object('member',p.member_id,'used_at',p.used_at,'made_at',l.made_at,'expires_at',l.expires_at) order by l.made_at desc)
    from hx_famlink_people p join hx_famlinks l on l.key_hash=p.key_hash
    where l.household_id=s.hid and (p.used_at is not null or l.expires_at > now())), '[]'::jsonb));
end $$;

revoke all on function public.hx_famlink_make(text,jsonb) from public;
revoke all on function public.hx_famlink_peek(text) from public;
revoke all on function public.hx_famlink_join(text,text,text) from public;
revoke all on function public.hx_famlink_list(text) from public;
grant execute on function public.hx_famlink_make(text,jsonb) to anon, authenticated;
grant execute on function public.hx_famlink_peek(text) to anon, authenticated;
grant execute on function public.hx_famlink_join(text,text,text) to anon, authenticated;
grant execute on function public.hx_famlink_list(text) to anon, authenticated;
