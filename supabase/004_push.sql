-- 004: phone push notifications (Web Push) for chat and messages
create table if not exists public.hx_push_subs(
  household_id uuid not null references public.hx_households(id) on delete cascade,
  member_id text not null,
  endpoint text primary key,
  sub jsonb not null,
  created_at timestamptz not null default now());
alter table public.hx_push_subs enable row level security;
revoke all on public.hx_push_subs from anon, authenticated;
create table if not exists public.hx_secrets(k text primary key, v text not null);
alter table public.hx_secrets enable row level security;
revoke all on public.hx_secrets from anon, authenticated;
insert into public.hx_secrets(k,v) values('vapid_public','BMBh-P9_9po-NikReSAofx2njg_XI1HGh1r-oGzpDDwnroFousWlzglbHYG6WeM3HbCGqgLk1zvjcfQKYdLFjrg'),('vapid_private','<VAPID_PRIVATE_KEY set in DB only>')
  on conflict(k) do update set v=excluded.v;

create or replace function public.hx_sub_save(p_token text, p_sub jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare h uuid; mm text; f boolean;
begin
  select hid,mid,fam into h,mm,f from hx_sess(p_token);
  
  if coalesce(p_sub->>'endpoint','') !~ '^https://' then raise exception 'bad sub'; end if;
  insert into hx_push_subs(household_id,member_id,endpoint,sub) values(h,mm,p_sub->>'endpoint',p_sub)
  on conflict(endpoint) do update set household_id=excluded.household_id, member_id=excluded.member_id, sub=excluded.sub;
  return jsonb_build_object('ok',true);
end $$;
revoke all on function public.hx_sub_save(text,jsonb) from public;
grant execute on function public.hx_sub_save(text,jsonb) to anon, authenticated;

-- called only by the hx-notify edge function (service role)
create or replace function public.hx_notify_targets(p_token text, p_for text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare h uuid; mm text; f boolean; nm text; hn text;
begin
  select hid,mid,fam into h,mm,f from hx_sess(p_token);
  
  select coalesce(d.data->>'name',m.name) into nm from hx_members m
    left join hx_docs d on d.household_id=m.household_id and d.col='people' and d.id=m.id
    where m.household_id=h and m.id=mm;
  select name into hn from hx_households where id=h;
  return jsonb_build_object('from',nm,'home',hn,
    'pub',(select v from hx_secrets where k='vapid_public'),
    'priv',(select v from hx_secrets where k='vapid_private'),
    'subs',coalesce((select jsonb_agg(sub) from hx_push_subs p where p.household_id=h and p.member_id<>mm
       and (coalesce(p_for,'all')='all' or p.member_id=p_for)),'[]'::jsonb));
end $$;
revoke all on function public.hx_notify_targets(text,text) from public, anon, authenticated;
grant execute on function public.hx_notify_targets(text,text) to service_role;

create or replace function public.hx_sub_drop(p_endpoint text)
returns void language sql security definer set search_path=public as $$ delete from hx_push_subs where endpoint=p_endpoint $$;
revoke all on function public.hx_sub_drop(text) from public, anon, authenticated;
grant execute on function public.hx_sub_drop(text) to service_role;
