-- 060 (written 1 Jan 2027, NOT APPLIED YET): Full view / Half view is kept by the server too, and a family group takes 15 people.
-- 1. hx_hid adds the key 'money' for a person who is not a head and is not in prefs "monshare" (= Half view). Work homes and homes without any head are not touched.
-- 2. hx_hidden: with 'money' (or 'bills', a head set to Half view) other people's bills, spending, salary rows, bill photos and the income / month totals are not sent.
--    A person's own entries always come. Nothing is deleted or changed in any saved entry.
-- 3. hx_cap_of: 15 for a group, 50 for a trip group; a group that already has more people keeps its number. hx_home_cap_set: a head can choose up to 15 (trip: 50).
-- Way back: hx_hid and hx_hidden as in 045/046/049, hx_cap_of and hx_home_cap_set as in 055.
create or replace function public.hx_hid(p_hid uuid, p_mid text) returns text[]
language sql stable security definer set search_path to 'public' as $function$
  select (case when exists(select 1 from hx_docs t where t.household_id=p_hid and t.col='prefs' and t.id='triponly' and not t.deleted) then array_remove(q.x,'vac') else q.x end)
   || (case when not coalesce((select m.adm from hx_members m where m.household_id=p_hid and m.id=p_mid),false)
        and exists(select 1 from hx_members m where m.household_id=p_hid and m.adm)
        and not hx_is_work(p_hid)
        and not exists(select 1 from hx_docs s where s.household_id=p_hid and s.col='prefs' and s.id='monshare' and not s.deleted and jsonb_typeof(s.data->'v')='array' and (s.data->'v') ? p_mid)
       then array['money'] else '{}'::text[] end)
  from (
  select case when coalesce((select m.adm from hx_members m where m.household_id=p_hid and m.id=p_mid),false)
     and (exists(select 1 from hx_docs d where d.household_id=p_hid and d.col='people' and d.id=p_mid and not d.deleted and d.data->>'main'='true')
          or not exists(select 1 from hx_docs d where d.household_id=p_hid and d.col='people' and not d.deleted and d.data->>'main'='true')) then '{}'::text[]
   else coalesce((select array(select jsonb_array_elements_text(case when jsonb_typeof(d.data->'hideT')='array' then d.data->'hideT' else '[]'::jsonb end)) from hx_docs d where d.household_id=p_hid and d.col='people' and d.id=p_mid and not d.deleted),'{}'::text[]) end as x) q $function$;

create or replace function public.hx_hidden(hid text[], col text, d jsonb, mid text) returns boolean
language sql immutable as $function$
  select coalesce(cardinality(hid),0)>0 and d is not null and coalesce(d->>'by','')<>mid and coalesce(d->>'who','')<>mid and coalesce(d->>'cook','')<>mid and coalesce(d->>'driver','')<>mid and coalesce(d->>'to','')<>mid
   and not (mid = any(string_to_array(coalesce(d->>'for',''),',')))
   and ((col in ('meds','hcare') and 'meds'=any(hid)) or (col='reports' and coalesce(d->>'kind','')<>'bill' and 'meds'=any(hid)) or (col='items' and 'list'=any(hid)) or (col='vehicles' and 'veh'=any(hid))
     or (col='notes' and coalesce(d->>'kind','')='place' and 'place'=any(hid)) or (col='howto' and 'howto'=any(hid)) or (col='meals' and 'food'=any(hid)) or (col='cfg' and coalesce(d->>'kind','')='trip' and 'vac'=any(hid))
     or (('money'=any(hid) or 'bills'=any(hid)) and (col in ('bills','spend') or (col in ('team','petty') and coalesce(d->>'pid','')<>mid) or (col='reports' and coalesce(d->>'kind','')='bill') or (col='cfg' and (coalesce(d->>'kind','')='fixm' or d ? 'income'))))) $function$;

create or replace function public.hx_cap_of(p_hid uuid) returns int
language sql stable security definer set search_path to 'public' as $function$
  select case when exists(select 1 from hx_docs where household_id=p_hid and col='prefs' and id='triponly' and not deleted)
    then coalesce((select cap from hx_households where id=p_hid),50)
    when hx_is_work(p_hid) then coalesce((select cap from hx_households where id=p_hid),30)
    else greatest(least(coalesce((select cap from hx_households where id=p_hid),15),15),(select count(*)::int from hx_members where household_id=p_hid)) end $function$;

create or replace function public.hx_home_cap_set(p_token text, p_n int) returns jsonb
language plpgsql security definer set search_path to 'public' as $function$
declare s record; n int; mx int;
begin
  select * into s from hx_sess(p_token);
  if not hx_is_head(s.hid,s.mid) then return jsonb_build_object('error','head'); end if;
  select count(*) into n from hx_members where household_id=s.hid;
  mx := case when exists(select 1 from hx_docs where household_id=s.hid and col='prefs' and id='triponly' and not deleted) then 50 when hx_is_work(s.hid) then 50 else greatest(15,n) end;
  if p_n is null or p_n < greatest(n,2) or p_n > mx then return jsonb_build_object('error','range','min',greatest(n,2),'max',mx); end if;
  update hx_households set cap=p_n where id=s.hid;
  return jsonb_build_object('ok',true,'cap',p_n,'n',n);
end $function$;
