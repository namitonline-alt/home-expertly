-- 062 (1 Jan 2027): a head sees "… wants to join" also when their own page or another group is open. Read only; adds one function, changes nothing else.
create or replace function hx_join_heads(p_acc text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare a uuid;
begin
  a := hx_acc_sess(p_acc);
  return jsonb_build_object('reqs',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'name',r.name,'code',h.code,'home_name',hx_home_nm(h.id)) order by r.created_at)
    from hx_acc_members am join hx_households h on h.id=am.household_id join hx_join_reqs r on r.household_id=h.id
    where am.account_id=a and (am.until is null or am.until>now()) and h.gone_at is null and h.personal_of is null
      and r.status='wait' and r.created_at>now()-interval '30 days' and hx_is_head(h.id,am.member_id)
      and not exists(select 1 from hx_docs d where d.household_id=h.id and d.col='prefs' and d.id='htype' and d.data->>'v'='work')),'[]'::jsonb));
end $$;
revoke all on function hx_join_heads(text) from public;
grant execute on function hx_join_heads(text) to anon, authenticated, service_role;
