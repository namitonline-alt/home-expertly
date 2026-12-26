-- 057: the My Homes list says where I am head; a head renames a group from the list. Functions only.
-- (applied 26 Dec 2026 as migration homezy_057_group_list_edit; hx_acc_list gained 'head', new hx_acc_rename(p_acc,p_code,p_name))
create or replace function public.hx_acc_list(p_account uuid) returns jsonb language sql security definer set search_path to 'public' as $function$
  select coalesce(jsonb_agg(jsonb_build_object('code',h.code,'name',hx_home_nm(h.id),'member',am.member_id,'me',m.name,
      'personal',h.personal_of is not null,'until',am.until,'n',(select count(*) from hx_members x where x.household_id=h.id),
      'head',hx_is_head(h.id,am.member_id))
    order by (h.personal_of is not null) desc, am.added_at),'[]'::jsonb)
  from hx_acc_members am join hx_households h on h.id=am.household_id
  join hx_members m on m.household_id=am.household_id and m.id=am.member_id
  where am.account_id=p_account and (am.until is null or am.until>now()) and h.gone_at is null $function$;

create or replace function public.hx_acc_rename(p_acc text, p_code text, p_name text) returns jsonb
language plpgsql security definer set search_path to 'public' as $function$
declare a uuid; h hx_households; mid text; nm text := left(nullif(trim(regexp_replace(coalesce(p_name,''),'\s+',' ','g')),''),40); trip boolean;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(trim(coalesce(p_code,''))) and gone_at is null;
  if h.id is null or h.personal_of is not null then return jsonb_build_object('error','none'); end if;
  select member_id into mid from hx_acc_members where account_id=a and household_id=h.id and (until is null or until>now());
  if mid is null then return jsonb_build_object('error','none'); end if;
  if not hx_is_head(h.id,mid) then return jsonb_build_object('error','head'); end if;
  if nm is null then return jsonb_build_object('error','name'); end if;
  trip := exists(select 1 from hx_docs where household_id=h.id and col='prefs' and id='triponly' and not deleted);
  insert into hx_docs(household_id,col,id,data,deleted,updated_at,updated_by)
    values(h.id,'prefs','hname',jsonb_build_object('v',nm,'by',mid,'ts',(extract(epoch from clock_timestamp())*1000)::bigint) || case when trip then jsonb_build_object('tn',1) else '{}'::jsonb end,false,clock_timestamp(),mid)
  on conflict (household_id,col,id) do update set data=hx_docs.data || excluded.data, deleted=false, updated_at=clock_timestamp(), updated_by=excluded.updated_by;
  return jsonb_build_object('ok',true,'name',nm,'homes',hx_acc_list(a));
end $function$;
grant execute on function public.hx_acc_rename(text,text,text) to anon, authenticated;
