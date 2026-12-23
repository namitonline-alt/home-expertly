-- 031 (23 Dec 2026): a push to the Home's heads when someone asks to join (edge function hx-joinpush). Applied to Techno X.
alter table hx_join_reqs add column if not exists pushed_at timestamptz;
create or replace function hx_join_push_targets(p_acc text, p_key text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare a uuid; l hx_home_links; r hx_join_reqs;
begin
  a := hx_acc_sess(p_acc);
  select * into l from hx_home_links where key=left(coalesce(p_key,''),40);
  if l.key is null then return jsonb_build_object('subs','[]'::jsonb); end if;
  select * into r from hx_join_reqs where account_id=a and household_id=l.household_id and status='wait'
    and (pushed_at is null or pushed_at < now()-interval '6 hours') order by created_at desc limit 1 for update;
  if r.id is null then return jsonb_build_object('subs','[]'::jsonb); end if;
  update hx_join_reqs set pushed_at=now() where id=r.id;
  return jsonb_build_object('from',r.name,'home',hx_home_nm(l.household_id),
    'pub',(select v from hx_secrets where k='vapid_public'),
    'priv',(select v from hx_secrets where k='vapid_private'),
    'subs',coalesce((select jsonb_agg(p.sub) from hx_push_subs p where p.household_id=l.household_id
       and hx_is_head(p.household_id,p.member_id)),'[]'::jsonb));
end $$;
revoke all on function hx_join_push_targets(text,text) from public, anon, authenticated;
grant execute on function hx_join_push_targets(text,text) to service_role;
