-- Self sign-up for new households + plan/trial fields.
alter table public.hx_households
  add column if not exists plan text not null default 'trial',
  add column if not exists valid_until timestamptz not null default (now() + interval '30 days'),
  add column if not exists country text not null default 'IN',
  add column if not exists owner_phone text;
update public.hx_households set plan='family', valid_until=now()+interval '10 years' where name='Sunview';

create or replace function public.hx_signup(p_home text, p_name text, p_pin text, p_country text, p_phone text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare h uuid; c text; t text; tries int := 0;
begin
  p_home := left(trim(coalesce(p_home,'')),60); p_name := left(trim(coalesce(p_name,'')),40);
  if p_home='' or p_name='' then return jsonb_build_object('error','name'); end if;
  if coalesce(p_pin,'') !~ '^[0-9]{4}$' then return jsonb_build_object('error','pin'); end if;
  -- simple abuse guard: at most 30 new homes per hour overall
  if (select count(*) from hx_households where created_at > now()-interval '1 hour') >= 30 then
    return jsonb_build_object('error','busy'); end if;
  loop
    c := (select string_agg(substr('ABCDEFGHJKMNPQRSTUVWXYZ23456789',1+floor(random()*31)::int,1),'') from generate_series(1,7));
    exit when not exists(select 1 from hx_households where code=c);
    tries := tries+1; if tries>10 then raise exception 'code gen failed'; end if;
  end loop;
  insert into hx_households(name,code,country,owner_phone) values(p_home,c,coalesce(nullif(upper(p_country),''),'IN'),nullif(trim(coalesce(p_phone,'')),''))
    returning id into h;
  insert into hx_members(household_id,id,name,fam,pin_hash) values(h,'p1',p_name,true,extensions.crypt(p_pin,extensions.gen_salt('bf')));
  insert into hx_docs(household_id,col,id,data,updated_by) values
    (h,'people','p1',jsonb_build_object('name',p_name,'phone',coalesce(p_phone,'')),'p1'),
    (h,'prefs','region',jsonb_build_object('v',coalesce(nullif(upper(p_country),''),'IN')),'p1');
  t := encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_sessions(token,household_id,member_id) values(t,h,'p1');
  return jsonb_build_object('code',c,'token',t,'member','p1');
end $$;

create or replace function public.hx_home(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s record; r jsonb;
begin
  select * into s from hx_sess(p_token);
  select jsonb_build_object('name',name,'plan',plan,'valid_until',valid_until,'active',valid_until>now()) into r from hx_households where id=s.hid;
  return r;
end $$;

revoke all on function public.hx_signup(text,text,text,text,text), public.hx_home(text) from public;
grant execute on function public.hx_signup(text,text,text,text,text), public.hx_home(text) to anon, authenticated;

-- Expired plan = read-only: block writes to docs.
create or replace function public.hx_docs_plan_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists(select 1 from hx_households where id=new.household_id and valid_until < now()) then
    raise exception 'plan expired';
  end if;
  return new;
end $$;
revoke all on function public.hx_docs_plan_guard() from public, anon, authenticated;
drop trigger if exists hx_docs_plan_guard on public.hx_docs;
create trigger hx_docs_plan_guard before insert or update on public.hx_docs for each row execute function public.hx_docs_plan_guard();
