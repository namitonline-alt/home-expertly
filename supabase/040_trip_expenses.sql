-- 040: trips and trip expenses (applied 24 Dec 2026 as homezy_040_trip_expenses)
-- hx_push: a member without Full view may write cfg only for their own trip; a trip (cfg kind trip)
-- and a trip expense (notes kind tripx) can be edited or deleted only by the person who made it; new ones get by = sender.
-- hx_doc_vis + hx_pull: trips are sent only to the maker, or when see = all / that person; non-family members can receive them.
-- Roll back: run the same replaces the other way round (new text -> old text) on the three functions.
do $t$
declare d text;
begin
 -- hx_push
 select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n2 on n2.oid=p.pronamespace where n2.nspname='public' and p.proname='hx_push';
 if position($a$if not s.fam and c in ('bills','spend','team','cfg') then skipped:=skipped+1; continue; end if;$a$ in d)=0 or position($a$    select data into cur from hx_docs where household_id=s.hid and col=c and id=i and not deleted;$a$ in d)=0 then raise exception 'ANCHOR_PUSH'; end if;
 d := replace(d, $a$if not s.fam and c in ('bills','spend','team','cfg') then skipped:=skipped+1; continue; end if;$a$, $a$if not s.fam and c in ('bills','spend','team') then skipped:=skipped+1; continue; end if;$a$);
 d := replace(d, $a$    select data into cur from hx_docs where household_id=s.hid and col=c and id=i and not deleted;$a$, $a$    select data into cur from hx_docs where household_id=s.hid and col=c and id=i and not deleted;
    if not s.fam and c='cfg' and not ((cur is null and not isdel and coalesce(o->>'kind','')='trip' and coalesce(o->>'by','')=s.mid) or (cur is not null and coalesce(cur->>'kind','')='trip' and cur->>'by'=s.mid and (isdel or coalesce(o->>'kind','')='trip'))) then skipped:=skipped+1; continue; end if;
    if cur is not null and coalesce(cur->>'by','')<>s.mid and ((c='notes' and coalesce(cur->>'kind','')='tripx') or (c='cfg' and coalesce(cur->>'kind','')='trip')) then skipped:=skipped+1; continue; end if;
    if cur is null and not isdel and ((c='notes' and coalesce(o->>'kind','')='tripx') or (c='cfg' and coalesce(o->>'kind','')='trip')) then o := o || jsonb_build_object('by',s.mid); end if;$a$);
 execute d;
 -- hx_doc_vis
 select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n2 on n2.oid=p.pronamespace where n2.nspname='public' and p.proname='hx_doc_vis';
 if position($a$(p_fam or (p_col='cfg' and coalesce(d->>'kind','') in ('wfold','wfn')$a$ in d)=0 or position($a$  and (d->>'by'=p_mid or case$a$ in d)=0 then raise exception 'ANCHOR_VIS'; end if;
 d := replace(d, $a$(p_fam or (p_col='cfg' and coalesce(d->>'kind','') in ('wfold','wfn')$a$, $a$(p_fam or (p_col='cfg' and coalesce(d->>'kind','')='trip') or (p_col='cfg' and coalesce(d->>'kind','') in ('wfold','wfn')$a$);
 d := replace(d, $a$  and (d->>'by'=p_mid or case$a$, $a$  and (p_col<>'cfg' or coalesce(d->>'kind','')<>'trip' or d->>'by'=p_mid or coalesce(d->>'see','')='all' or d->>'see'=p_mid)
  and (d->>'by'=p_mid or case$a$);
 execute d;
 -- hx_pull
 select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n2 on n2.oid=p.pronamespace where n2.nspname='public' and p.proname='hx_pull';
 if position($a$(s.fam or (d.col='cfg' and coalesce(d.data->>'kind','') in ('wfold','wfn')$a$ in d)=0 or position($a$        and (d.data->>'by'=s.mid or case$a$ in d)=0 then raise exception 'ANCHOR_PULL'; end if;
 d := replace(d, $a$(s.fam or (d.col='cfg' and coalesce(d.data->>'kind','') in ('wfold','wfn')$a$, $a$(s.fam or (d.col='cfg' and coalesce(d.data->>'kind','')='trip') or (d.col='cfg' and coalesce(d.data->>'kind','') in ('wfold','wfn')$a$);
 d := replace(d, $a$        and (d.data->>'by'=s.mid or case$a$, $a$        and (d.col<>'cfg' or coalesce(d.data->>'kind','')<>'trip' or d.data->>'by'=s.mid or coalesce(d.data->>'see','')='all' or d.data->>'see'=s.mid)
        and (d.data->>'by'=s.mid or case$a$);
 execute d;
end $t$;
