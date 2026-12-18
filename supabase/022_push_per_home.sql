-- 022: one phone can get notifications from BOTH its homes (Home 1 and Home 2).
-- Before, the push endpoint was the primary key, so the home opened last "stole" the phone's subscription.
alter table public.hx_push_subs drop constraint if exists hx_push_subs_pkey;
alter table public.hx_push_subs add constraint hx_push_subs_pkey primary key (endpoint, household_id);
create or replace function public.hx_sub_save(p_token text, p_sub jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare h uuid; mm text; f boolean;
begin
  select hid,mid,fam into h,mm,f from hx_sess(p_token);
  if coalesce(p_sub->>'endpoint','') !~ '^https://' then raise exception 'bad sub'; end if;
  insert into hx_push_subs(household_id,member_id,endpoint,sub) values(h,mm,p_sub->>'endpoint',p_sub)
  on conflict(endpoint,household_id) do update set member_id=excluded.member_id, sub=excluded.sub;
  return jsonb_build_object('ok',true);
end $$;
revoke all on function public.hx_sub_save(text,jsonb) from public;
grant execute on function public.hx_sub_save(text,jsonb) to anon, authenticated;
