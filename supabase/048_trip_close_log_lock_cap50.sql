-- 048 (24 Dec 2026): trip groups up to 50 people; a closed trip account; the record of changes is locked.
-- 1) A Home that is a trip group (prefs doc "triponly") may hold 50 people, every other Home stays at 30.
create or replace function public.hx_members_cap() returns trigger language plpgsql security definer set search_path to 'public' as $function$
declare cap int := 30;
begin
  if exists(select 1 from hx_docs where household_id=new.household_id and col='prefs' and id='triponly' and not deleted) then cap := 50; end if;
  if (select count(*) from hx_members where household_id=new.household_id) >= cap then
    raise exception 'home full: max % people', cap;
  end if;
  return new;
end $function$;
-- 2) hx_push: only a head may mark a Home as a trip group; record lines (tripx need 5) can never be changed or deleted;
--    while the trip maker has closed the trip (trip.closed = true) no trip entry is added, changed or removed,
--    except "I paid" (need 3), "I got it" (need 4) and new record lines.
do $m$
declare d text; a text; n text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace where ns.nspname='public' and p.proname='hx_push';
  a := $a$    if cur is null and not isdel and ((c='notes' and coalesce(o->>'kind','')='tripx') or (c='cfg' and coalesce(o->>'kind','')='trip')) then o := o || jsonb_build_object('by',s.mid); end if;$a$;
  n := $n$    if c='prefs' and i='triponly' and not myadm then skipped:=skipped+1; continue; end if;
    if c='notes' and cur is not null and coalesce(cur->>'kind','')='tripx' and coalesce(cur->>'need','')='5' then skipped:=skipped+1; continue; end if;
    if c='notes' and (coalesce(cur->>'kind','')='tripx' or (cur is null and not isdel and coalesce(o->>'kind','')='tripx'))
       and (coalesce(coalesce(cur,o)->>'need','') not in ('3','4','5') or (cur is not null and not isdel and coalesce(o->>'need','') not in ('3','4')))
       and exists(select 1 from hx_docs t where t.household_id=s.hid and t.col='cfg' and t.id=coalesce(cur,o)->>'trip' and not t.deleted and t.data->>'kind'='trip' and t.data->>'closed'='true')
    then skipped:=skipped+1; continue; end if;
$n$;
  if position('triponly' in d) > 0 then raise notice '048 already applied'; return; end if;
  if (length(d)-length(replace(d,a,'')))/length(a) <> 1 then raise exception '048: anchor not found exactly once'; end if;
  execute replace(d, a, n || a);
end $m$;
