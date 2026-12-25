-- 051: the person who made a trip group can take it off everyone's list after its last date.
-- Nothing is erased: the group only gets a mark, and can be brought back for 30 days.
alter table hx_households add column if not exists gone_at timestamptz;
alter table hx_households add column if not exists gone_by text;

create or replace function public.hx_acc_list(p_account uuid)
 returns jsonb language sql security definer set search_path to 'public' as $function$
  select coalesce(jsonb_agg(jsonb_build_object('code',h.code,'name',hx_home_nm(h.id),'member',am.member_id,'me',m.name,
      'personal',h.personal_of is not null,'until',am.until,'n',(select count(*) from hx_members x where x.household_id=h.id))
    order by (h.personal_of is not null) desc, am.added_at),'[]'::jsonb)
  from hx_acc_members am join hx_households h on h.id=am.household_id
  join hx_members m on m.household_id=am.household_id and m.id=am.member_id
  where am.account_id=p_account and (am.until is null or am.until>now()) and h.gone_at is null $function$;

create or replace function public.hx_acc_open(p_acc text, p_code text)
 returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $function$
declare a uuid; h hx_households; mid text; t text; m hx_members; u timestamptz;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(trim(coalesce(p_code,'')));
  if h.id is null then return jsonb_build_object('error','none'); end if;
  if h.gone_at is not null then return jsonb_build_object('error','none'); end if;
  select member_id, until into mid, u from hx_acc_members where account_id=a and household_id=h.id;
  if mid is null then return jsonb_build_object('error','none'); end if;
  if u is not null and u < now() then perform hx_acc_close(h.id,mid); return jsonb_build_object('error','over'); end if;
  select * into m from hx_members where household_id=h.id and id=mid;
  if m.id is null then
    delete from hx_acc_members where account_id=a and household_id=h.id;
    return jsonb_build_object('error','gone');
  end if;
  t := encode(extensions.gen_random_bytes(24),'hex');
  delete from hx_sessions where household_id=h.id and member_id=mid;
  delete from hx_push_subs where household_id=h.id and member_id=mid;
  insert into hx_sessions(token,household_id,member_id) values(t,h.id,mid);
  return jsonb_build_object('token',t,'member',mid,'home',h.code,'home_name',hx_home_nm(h.id),'name',m.name);
end $function$;

-- p_on true: take the trip group off the list. p_on false: bring it back (within 30 days).
create or replace function public.hx_acc_tripgone(p_acc text, p_code text, p_on boolean)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare a uuid; h hx_households; mid text; today text;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(trim(coalesce(p_code,'')));
  if h.id is null or h.personal_of is not null then return jsonb_build_object('error','none'); end if;
  if not exists(select 1 from hx_docs where household_id=h.id and col='prefs' and id='triponly' and not deleted) then
    return jsonb_build_object('error','nottrip'); end if;
  select member_id into mid from hx_acc_members where account_id=a and household_id=h.id and (until is null or until>now());
  if mid is null then return jsonb_build_object('error','none'); end if;
  if not coalesce((select adm from hx_members where household_id=h.id and id=mid),false) then
    return jsonb_build_object('error','head'); end if;
  if coalesce(p_on,false) then
    if h.gone_at is not null then return jsonb_build_object('ok',true,'homes',hx_acc_list(a)); end if;
    today := to_char(now() at time zone 'Asia/Kolkata','YYYY-MM-DD');
    if exists(select 1 from hx_docs d where d.household_id=h.id and d.col='cfg' and not d.deleted and d.data->>'kind'='trip'
        and coalesce(nullif(d.data->>'to',''),nullif(d.data->>'from',''),'9999') >= today) then
      return jsonb_build_object('error','early'); end if;
    update hx_households set gone_at=now(), gone_by=mid where id=h.id;
  else
    if h.gone_at is null then return jsonb_build_object('ok',true,'homes',hx_acc_list(a)); end if;
    if h.gone_at < now() - interval '30 days' then return jsonb_build_object('error','late'); end if;
    update hx_households set gone_at=null, gone_by=null where id=h.id;
  end if;
  return jsonb_build_object('ok',true,'homes',hx_acc_list(a));
end $function$;

-- Removed trip groups this person may bring back (only where they are a head, only for 30 days).
create or replace function public.hx_acc_gone(p_acc text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare a uuid;
begin
  a := hx_acc_sess(p_acc);
  return jsonb_build_object('gone',(select coalesce(jsonb_agg(jsonb_build_object('code',h.code,'name',hx_home_nm(h.id),'at',h.gone_at) order by h.gone_at desc),'[]'::jsonb)
    from hx_acc_members am join hx_households h on h.id=am.household_id
    join hx_members m on m.household_id=am.household_id and m.id=am.member_id
    where am.account_id=a and (am.until is null or am.until>now()) and m.adm and h.gone_at > now() - interval '30 days'));
end $function$;

revoke all on function public.hx_acc_tripgone(text,text,boolean) from public;
revoke all on function public.hx_acc_gone(text) from public;
grant execute on function public.hx_acc_tripgone(text,text,boolean) to anon, authenticated;
grant execute on function public.hx_acc_gone(text) to anon, authenticated;
