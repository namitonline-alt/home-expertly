-- 065: one number, one name in a group. When someone asks to join, the Head's list also says which existing member it is:
-- as before the one invited by number; else the member this same account was before; else the one member (never a Head) whose written number is the account's own.
-- It only suggests: nobody comes in and nothing is tied before a Head presses Allow (hx_join_allow is not changed).
create or replace function public.hx_join_same(p_hid uuid, p_acc uuid) returns text language sql stable security definer set search_path to 'public' as $$
  with free as (select d.id, d.data, coalesce((d.data->>'gone')::boolean,false) gone from hx_docs d join hx_members m on m.household_id=d.household_id and m.id=d.id
      where d.household_id=p_hid and d.col='people' and not d.deleted and not coalesce(m.adm,false) and not hx_is_head(p_hid,d.id)
        and not exists(select 1 from hx_acc_members x where x.household_id=p_hid and x.member_id=d.id and x.account_id<>p_acc)),
  num as (select f.id, f.gone from free f join hx_accounts a on a.id=p_acc and a.phone_hash=hx_acc_ph(f.data->>'phone'))
  select coalesce(
    (select f.id from hx_join_reqs r join free f on f.id=r.member_id where r.household_id=p_hid and r.account_id=p_acc and r.status='ok' order by r.decided_at desc limit 1),
    (select min(id) from num where not gone having count(*)=1),
    (select min(id) from num having count(*)=1)) $$;
revoke all on function public.hx_join_same(uuid,uuid) from public, anon, authenticated;
do $mig$
declare t text; a text := 'where ac.id=r.account_id and p.household_id=r.household_id limit 1)) order by r.created_at)';
begin
  t := pg_get_functiondef('public.hx_join_list(text)'::regprocedure);
  if t ~ 'hx_join_same' or (length(t)-length(replace(t,a,'')))<>length(a) then raise exception 'hx_join_list'; end if;
  t := replace(t,a,'where ac.id=r.account_id and p.household_id=r.household_id limit 1),''same'',hx_join_same(r.household_id,r.account_id)) order by r.created_at)');
  execute t;
end $mig$;
-- A Head writes a number by hand: is a person of this group already in with it? (people who came by a link have no written number)
create or replace function public.hx_num_in(p_token text, p_phone text) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare s record;
begin
  select * into s from hx_sess(p_token);
  if not hx_is_head(s.hid,s.mid) then return '{}'::jsonb; end if;
  return jsonb_build_object('member',(select am.member_id from hx_acc_members am join hx_accounts a on a.id=am.account_id
    join hx_docs d on d.household_id=am.household_id and d.col='people' and d.id=am.member_id and not d.deleted
    where am.household_id=s.hid and a.phone_hash=hx_acc_ph(p_phone) and (am.until is null or am.until>now()) limit 1));
end $$;
revoke all on function public.hx_num_in(text,text) from public;
grant execute on function public.hx_num_in(text,text) to anon, authenticated;
