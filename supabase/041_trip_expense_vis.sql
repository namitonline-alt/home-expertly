-- 041: trip expenses follow the trip (applied 24 Dec 2026 as homezy_041_trip_expense_vis)
-- A trip expense (notes kind tripx, field trip) is seen by its writer and by whoever can see the trip.
-- hx_push: a new expense needs a trip the sender can see; an expense keeps its trip; when a trip's 'see' changes or the trip is removed, its expenses are re-sent.
-- Roll back: run the replaces the other way round.
do $t$
declare d text;
begin
 select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n2 on n2.oid=p.pronamespace where n2.nspname='public' and p.proname='hx_push';
 if position($a$then o := o || jsonb_build_object('by',s.mid); end if;
    if c<>'people' then$a$ in d)=0 or position($a$updated_by=excluded.updated_by;
$a$ in d)=0 then raise exception 'ANCHOR_PUSH'; end if;
 d := replace(d, $a$then o := o || jsonb_build_object('by',s.mid); end if;
    if c<>'people' then$a$, $a$then o := o || jsonb_build_object('by',s.mid); end if;
    if cur is null and not isdel and c='notes' and coalesce(o->>'kind','')='tripx' and not exists(select 1 from hx_docs t where t.household_id=s.hid and t.col='cfg' and t.id=o->>'trip' and not t.deleted and t.data->>'kind'='trip' and (t.data->>'by'=s.mid or t.data->>'see'='all' or t.data->>'see'=s.mid)) then skipped:=skipped+1; continue; end if;
    if cur is not null and not isdel and c='notes' and (coalesce(cur->>'kind','')='tripx' or coalesce(o->>'kind','')='tripx') then
      if coalesce(cur->>'kind','')<>'tripx' then skipped:=skipped+1; continue; end if;
      o := o || jsonb_build_object('kind','tripx','trip',cur->'trip');
    end if;
    if c<>'people' then$a$);
 d := replace(d, $a$updated_by=excluded.updated_by;
$a$, $a$updated_by=excluded.updated_by;
    if c='cfg' and cur is not null and coalesce(cur->>'kind','')='trip' and (isdel or (cur->'see') is distinct from (o->'see')) then
      update hx_docs set updated_at=clock_timestamp() where household_id=s.hid and col='notes' and not deleted and data->>'kind'='tripx' and data->>'trip'=i;
    end if;
$a$);
 execute d;
 select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n2 on n2.oid=p.pronamespace where n2.nspname='public' and p.proname='hx_doc_vis';
 if position($a$(p_col<>'notes' or coalesce(d->>'for','all') in ('all','')$a$ in d)=0 or position($a$  and (d->>'by'=p_mid or case$a$ in d)=0 then raise exception 'ANCHOR_VIS'; end if;
 d := replace(d, $a$(p_col<>'notes' or coalesce(d->>'for','all') in ('all','')$a$, $a$(p_col<>'notes' or coalesce(d->>'kind','')='tripx' or coalesce(d->>'for','all') in ('all','')$a$);
 d := replace(d, $a$  and (d->>'by'=p_mid or case$a$, $a$  and (p_col<>'notes' or coalesce(d->>'kind','')<>'tripx' or d->>'by'=p_mid or exists(select 1 from hx_docs t where t.household_id=p_hid and t.col='cfg' and t.id=d->>'trip' and not t.deleted and t.data->>'kind'='trip' and (t.data->>'by'=p_mid or t.data->>'see'='all' or t.data->>'see'=p_mid)))
  and (d->>'by'=p_mid or case$a$);
 execute d;
 select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n2 on n2.oid=p.pronamespace where n2.nspname='public' and p.proname='hx_pull';
 if position($a$(d.col<>'notes' or coalesce(d.data->>'for','all') in ('all','')$a$ in d)=0 or position($a$        and (d.data->>'by'=s.mid or case$a$ in d)=0 then raise exception 'ANCHOR_PULL'; end if;
 d := replace(d, $a$(d.col<>'notes' or coalesce(d.data->>'for','all') in ('all','')$a$, $a$(d.col<>'notes' or coalesce(d.data->>'kind','')='tripx' or coalesce(d.data->>'for','all') in ('all','')$a$);
 d := replace(d, $a$        and (d.data->>'by'=s.mid or case$a$, $a$        and (d.col<>'notes' or coalesce(d.data->>'kind','')<>'tripx' or d.data->>'by'=s.mid or exists(select 1 from hx_docs t where t.household_id=s.hid and t.col='cfg' and t.id=d.data->>'trip' and not t.deleted and t.data->>'kind'='trip' and (t.data->>'by'=s.mid or t.data->>'see'='all' or t.data->>'see'=s.mid)))
        and (d.data->>'by'=s.mid or case$a$);
 execute d;
end $t$;
