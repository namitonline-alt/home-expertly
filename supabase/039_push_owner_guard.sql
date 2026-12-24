-- APPLIED 24 Dec 2026 ~4:25 PM IST as homezy_039_push_owner_guard (Techno X), after Rimcy's yes. hx_push owner guard (security test HIGH 2).
-- A member can no longer edit a doc they cannot see, change who sees someone else's doc, rewrite someone else's chat text, or post a new chat under another name.
-- Rolled-back tests on test home J77DW9D passed before (9 checks) and after applying (attack ops skipped, normal ops ok).
-- Roll back: remove the block from 'if not isdel and cur is not null and owner is not null and owner<>s.mid then' to the 'c=''chat'' then o := o || ... s.mid' line from hx_push.
do $t$
declare d text; anchor text := $a$      if not isdel and cur is not null and owner is not null and coalesce(o->>'by','')<>owner then o := o || jsonb_build_object('by',owner); end if;$a$;
 guard text := $g$      if not isdel and cur is not null and owner is not null and owner<>s.mid then
        if not hx_doc_vis(s.hid,s.mid,s.fam,c,cur) then skipped:=skipped+1; continue; end if;
        if c in ('notes','reports','cfg','chat','meds','hcare') and not (c='cfg' and coalesce(cur->>'kind','') in ('wfold','wfn') and s.fam and hx_is_work(s.hid)) and ((cur->'for') is distinct from (o->'for') or (cur->'priv') is distinct from (o->'priv') or (cur->'vis') is distinct from (o->'vis') or (cur->'vfor') is distinct from (o->'vfor') or (c in ('meds','reports','hcare') and (cur->'who') is distinct from (o->'who'))) then skipped:=skipped+1; continue; end if;
        if c='chat' and ((cur->'to') is distinct from (o->'to') or (cur->'text') is distinct from (o->'text') or (cur->'img') is distinct from (o->'img')) then skipped:=skipped+1; continue; end if;
      end if;
      if not isdel and cur is null and c='chat' then o := o || jsonb_build_object('by',s.mid); end if;
$g$;
 h uuid; r jsonb; res text := ''; x jsonb;
begin
 select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='hx_push';
 if position(anchor in d)=0 then raise exception 'ANCHOR_MISSING'; end if;
 if position('hx_doc_vis(s.hid,s.mid,s.fam,c,cur)' in d)>0 then raise exception 'ALREADY_APPLIED'; end if;
 execute replace(d, anchor, guard||anchor);
end $t$;
