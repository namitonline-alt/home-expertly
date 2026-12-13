-- Home Expertly: tables + secure RPCs. All tables prefixed hx_. No direct table access; everything goes through SECURITY DEFINER functions.
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.hx_households(
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text not null unique,
  created_at timestamptz not null default now());

create table if not exists public.hx_members(
  household_id uuid not null references public.hx_households(id) on delete cascade,
  id text not null,
  name text not null,
  fam boolean not null default false,
  pin_hash text not null,
  fails int not null default 0,
  locked_until timestamptz,
  primary key(household_id,id));

create table if not exists public.hx_sessions(
  token text primary key,
  household_id uuid not null references public.hx_households(id) on delete cascade,
  member_id text not null,
  created_at timestamptz not null default now(),
  last_seen timestamptz not null default now());
create index if not exists hx_sessions_member on public.hx_sessions(household_id,member_id);

create table if not exists public.hx_docs(
  household_id uuid not null references public.hx_households(id) on delete cascade,
  col text not null,
  id text not null,
  data jsonb not null default '{}'::jsonb,
  deleted boolean not null default false,
  updated_at timestamptz not null default clock_timestamp(),
  updated_by text,
  primary key(household_id,col,id));
create index if not exists hx_docs_since on public.hx_docs(household_id,updated_at);

alter table public.hx_households enable row level security;
alter table public.hx_members enable row level security;
alter table public.hx_sessions enable row level security;
alter table public.hx_docs enable row level security;
revoke all on public.hx_households, public.hx_members, public.hx_sessions, public.hx_docs from anon, authenticated;

-- session check (internal)
create or replace function public.hx_sess(p_token text, out hid uuid, out mid text, out fam boolean)
language plpgsql security definer set search_path = public as $$
begin
  select s.household_id, s.member_id, m.fam into hid, mid, fam
  from hx_sessions s join hx_members m on m.household_id=s.household_id and m.id=s.member_id
  where s.token=p_token and s.last_seen > now() - interval '180 days';
  if hid is null then raise exception 'session expired'; end if;
  update hx_sessions set last_seen=now() where token=p_token and last_seen < now() - interval '1 hour';
end $$;

create or replace function public.hx_members(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare h uuid;
begin
  select id into h from hx_households where code=upper(trim(p_code));
  if h is null then raise exception 'home code invalid'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'img',coalesce(d.data->>'img','')) order by m.id)
    from hx_members m left join hx_docs d on d.household_id=h and d.col='people' and d.id=m.id and not d.deleted
    where m.household_id=h),'[]'::jsonb);
end $$;

create or replace function public.hx_login(p_code text, p_member text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare h uuid; m hx_members; t text;
begin
  select id into h from hx_households where code=upper(trim(p_code));
  if h is null then return jsonb_build_object('error','code'); end if;
  select * into m from hx_members where household_id=h and id=p_member;
  if m.id is null then return jsonb_build_object('error','pin'); end if;
  if m.locked_until is not null and m.locked_until > now() then return jsonb_build_object('error','lock'); end if;
  if m.pin_hash <> extensions.crypt(coalesce(p_pin,''), m.pin_hash) then
    update hx_members set fails=case when fails+1>=5 then 0 else fails+1 end,
      locked_until=case when fails+1>=5 then now()+interval '5 minutes' else locked_until end
      where household_id=h and id=p_member;
    return jsonb_build_object('error','pin');
  end if;
  update hx_members set fails=0, locked_until=null where household_id=h and id=p_member;
  t := encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_sessions(token,household_id,member_id) values(t,h,p_member);
  return jsonb_build_object('token',t,'member',p_member);
end $$;

create or replace function public.hx_logout(p_token text)
returns void language sql security definer set search_path = public as $$
  delete from hx_sessions where token=p_token;
$$;

create or replace function public.hx_pull(p_token text, p_since timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s record; nowts timestamptz := clock_timestamp();
begin
  select * into s from hx_sess(p_token);
  return jsonb_build_object('now', nowts, 'docs', coalesce((
    select jsonb_agg(jsonb_build_object('col',d.col,'id',d.id,'deleted',d.deleted,
      'data', case when d.col='people' then (d.data - 'pin') || jsonb_build_object('fam',coalesce(m.fam,false)) else d.data end))
    from hx_docs d left join hx_members m on d.col='people' and m.household_id=d.household_id and m.id=d.id
    where d.household_id=s.hid
      and d.updated_at > coalesce(p_since,'1970-01-01'::timestamptz) - interval '20 seconds'
      and (s.fam or d.col not in ('bills','spend','team','cfg'))
      and (s.fam or d.col<>'meds' or d.data->>'who'=s.mid)
  ),'[]'::jsonb));
end $$;

create or replace function public.hx_push(p_token text, p_ops jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare s record; op jsonb; c text; i text; o jsonb; isdel boolean; pin text; ok int := 0; skipped int := 0;
  cols text[] := array['people','team','items','meds','bills','spend','notes','howto','chat','fixes','stock','guests','att','places','sos','shops','cfg','prefs','hcare'];
begin
  select * into s from hx_sess(p_token);
  if jsonb_typeof(p_ops)<>'array' then raise exception 'bad ops'; end if;
  for op in select * from jsonb_array_elements(p_ops) loop
    c := op->>'c'; i := op->>'id'; o := coalesce(op->'o','{}'::jsonb); isdel := coalesce((op->>'del')::boolean,false);
    if c is null or i is null or not (c = any(cols)) or length(i)>64 then skipped:=skipped+1; continue; end if;
    if not s.fam and c in ('bills','spend','team','cfg') then skipped:=skipped+1; continue; end if;
    if not s.fam and c='prefs' and i in ('food','region') then skipped:=skipped+1; continue; end if;
    if octet_length(o::text) > 400000 then raise exception 'size: item too large (photo too big?)'; end if;
    if c='people' then
      if not s.fam and (i<>s.mid or isdel) then skipped:=skipped+1; continue; end if;
      if isdel then
        if i=s.mid then skipped:=skipped+1; continue; end if;
        delete from hx_members where household_id=s.hid and id=i;
        delete from hx_sessions where household_id=s.hid and member_id=i;
      else
        pin := nullif(trim(coalesce(o->>'pin','')),'');
        o := o - 'pin' - 'id';
        if exists(select 1 from hx_members where household_id=s.hid and id=i) then
          update hx_members set name=coalesce(nullif(o->>'name',''),name),
            fam=case when s.fam and i<>s.mid and (o ? 'fam') then coalesce((o->>'fam')::boolean,false) else fam end,
            pin_hash=case when pin is not null then extensions.crypt(pin, extensions.gen_salt('bf')) else pin_hash end
          where household_id=s.hid and id=i;
        else
          insert into hx_members(household_id,id,name,fam,pin_hash)
          values(s.hid,i,coalesce(nullif(o->>'name',''),'?'),coalesce((o->>'fam')::boolean,false),extensions.crypt(coalesce(pin,'1234'), extensions.gen_salt('bf')));
        end if;
        o := o - 'fam';
      end if;
    end if;
    insert into hx_docs(household_id,col,id,data,deleted,updated_at,updated_by)
    values(s.hid,c,i,case when isdel then '{}'::jsonb else o - 'id' end,isdel,clock_timestamp(),s.mid)
    on conflict (household_id,col,id) do update set data=excluded.data, deleted=excluded.deleted, updated_at=excluded.updated_at, updated_by=excluded.updated_by;
    ok:=ok+1;
  end loop;
  return jsonb_build_object('ok',ok,'skipped',skipped);
end $$;

revoke all on function public.hx_sess(text) from public, anon, authenticated;
revoke all on function public.hx_members(text), public.hx_login(text,text,text), public.hx_logout(text), public.hx_pull(text,timestamptz), public.hx_push(text,jsonb) from public;
grant execute on function public.hx_members(text), public.hx_login(text,text,text), public.hx_logout(text), public.hx_pull(text,timestamptz), public.hx_push(text,jsonb) to anon, authenticated;
