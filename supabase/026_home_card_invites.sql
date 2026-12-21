-- 026: Home card invites. A head makes a card for one member: a private link (long random key) plus an
-- easy 6-digit code. One person, one use, 7 days. Nothing here changes existing members, PINs or data.
create table if not exists public.hx_invites(
  key_hash text primary key,
  household_id uuid not null references public.hx_households(id) on delete cascade,
  member_id text not null,
  code_hash text not null,
  made_by text not null,
  made_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '7 days',
  used_at timestamptz,
  fails int not null default 0
);
create index if not exists hx_invites_home on public.hx_invites(household_id, member_id);
alter table public.hx_invites enable row level security;
revoke all on public.hx_invites from public, anon, authenticated;

-- A head (adm, or fam when the home has no adm) makes a card for a member of the same home.
create or replace function public.hx_invite_make(p_token text, p_member text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare s record; me hx_members; m hx_members; k text; c text; hc text;
begin
  select * into s from hx_sess(p_token);
  if s.hid is null then return jsonb_build_object('error','login'); end if;
  select * into me from hx_members where household_id=s.hid and id=s.mid;
  if not (coalesce(me.adm,false) or (coalesce(me.fam,false) and not exists(select 1 from hx_members where household_id=s.hid and adm))) then
    return jsonb_build_object('error','head');
  end if;
  select * into m from hx_members where household_id=s.hid and id=p_member;
  if m.id is null then return jsonb_build_object('error','member'); end if;
  if (select count(*) from hx_invites where household_id=s.hid and made_at > now() - interval '1 day') >= 40 then
    return jsonb_build_object('error','many');
  end if;
  delete from hx_invites where household_id=s.hid and (member_id=p_member or expires_at < now() or used_at is not null);
  k := encode(extensions.gen_random_bytes(15),'hex');
  c := lpad((('x'||encode(extensions.gen_random_bytes(4),'hex'))::bit(32)::bigint % 1000000)::text, 6, '0');
  insert into hx_invites(key_hash,household_id,member_id,code_hash,made_by)
    values(encode(extensions.digest(k,'sha256'),'hex'), s.hid, p_member, extensions.crypt(c, extensions.gen_salt('bf',6)), s.mid);
  select code into hc from hx_households where id=s.hid;
  return jsonb_build_object('key',k,'code',c,'days',7,'home',hc,'name',m.name);
end $$;

-- The person holding the card link sees only: home name, their own name, and whether the card still works.
create or replace function public.hx_invite_peek(p_key text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare i hx_invites; h hx_households; m hx_members;
begin
  select * into i from hx_invites where key_hash=encode(extensions.digest(coalesce(p_key,''),'sha256'),'hex');
  if i.key_hash is null then return jsonb_build_object('error','none'); end if;
  if i.used_at is not null then return jsonb_build_object('error','used'); end if;
  if i.expires_at < now() or i.fails >= 5 then return jsonb_build_object('error','old'); end if;
  select * into h from hx_households where id=i.household_id;
  select * into m from hx_members where household_id=i.household_id and id=i.member_id;
  if m.id is null then return jsonb_build_object('error','none'); end if;
  return jsonb_build_object('home',h.code,'home_name',h.name,'name',m.name);
end $$;

-- Enter with the card: link key + 6-digit code. Five wrong codes close the card. One use only.
create or replace function public.hx_invite_use(p_key text, p_code text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare i hx_invites; h hx_households; m hx_members; t text;
begin
  select * into i from hx_invites where key_hash=encode(extensions.digest(coalesce(p_key,''),'sha256'),'hex') for update;
  if i.key_hash is null then return jsonb_build_object('error','none'); end if;
  if i.used_at is not null then return jsonb_build_object('error','used'); end if;
  if i.expires_at < now() or i.fails >= 5 then return jsonb_build_object('error','old'); end if;
  if i.code_hash <> extensions.crypt(regexp_replace(coalesce(p_code,''),'\D','','g'), i.code_hash) then
    update hx_invites set fails=fails+1 where key_hash=i.key_hash;
    return jsonb_build_object('error','code','left',greatest(0,4-i.fails));
  end if;
  select * into h from hx_households where id=i.household_id;
  select * into m from hx_members where household_id=i.household_id and id=i.member_id;
  if m.id is null then return jsonb_build_object('error','none'); end if;
  update hx_invites set used_at=now() where key_hash=i.key_hash;
  t := encode(extensions.gen_random_bytes(24),'hex');
  delete from hx_sessions where household_id=i.household_id and member_id=i.member_id;
  delete from hx_push_subs where household_id=i.household_id and member_id=i.member_id;
  insert into hx_sessions(token,household_id,member_id) values(t,i.household_id,i.member_id);
  return jsonb_build_object('token',t,'member',i.member_id,'home',h.code,'home_name',h.name,'name',m.name);
end $$;

revoke all on function public.hx_invite_make(text,text) from public;
revoke all on function public.hx_invite_peek(text) from public;
revoke all on function public.hx_invite_use(text,text) from public;
grant execute on function public.hx_invite_make(text,text) to anon, authenticated;
grant execute on function public.hx_invite_peek(text) to anon, authenticated;
grant execute on function public.hx_invite_use(text,text) to anon, authenticated;

-- Enter with only the 6-digit code when the phone already knows the home (no link key).
-- Strict: 5 wrong tries per home per hour, then wait.
create or replace function public.hx_invite_code(p_home text, p_code text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare h hx_households; i hx_invites; m hx_members; t text; c text;
begin
  select * into h from hx_households where code=upper(trim(p_home));
  if h.id is null then return jsonb_build_object('error','none'); end if;
  if (select count(*) from hx_login_fail where household_id=h.id and at > now() - interval '1 hour') >= 5 then
    return jsonb_build_object('error','lock');
  end if;
  c := regexp_replace(coalesce(p_code,''),'\D','','g');
  if length(c) <> 6 then return jsonb_build_object('error','code'); end if;
  select * into i from hx_invites where household_id=h.id and used_at is null and expires_at > now() and fails < 5
    and code_hash = extensions.crypt(c, code_hash) order by made_at desc limit 1 for update;
  if i.key_hash is null then
    insert into hx_login_fail(household_id) values(h.id);
    return jsonb_build_object('error','code');
  end if;
  select * into m from hx_members where household_id=h.id and id=i.member_id;
  if m.id is null then return jsonb_build_object('error','none'); end if;
  update hx_invites set used_at=now() where key_hash=i.key_hash;
  t := encode(extensions.gen_random_bytes(24),'hex');
  delete from hx_sessions where household_id=h.id and member_id=i.member_id;
  delete from hx_push_subs where household_id=h.id and member_id=i.member_id;
  insert into hx_sessions(token,household_id,member_id) values(t,h.id,i.member_id);
  return jsonb_build_object('token',t,'member',i.member_id,'home',h.code,'home_name',h.name,'name',m.name);
end $$;
revoke all on function public.hx_invite_code(text,text) from public;
grant execute on function public.hx_invite_code(text,text) to anon, authenticated;
