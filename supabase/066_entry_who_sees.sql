-- 066: the writer of a bill or a spending entry picks who sees it (vis='pick', vfor = names; empty = only the writer). Entries without the mark: exactly as before.
-- hx_hidden is asked by hx_pull and by hx_doc_vis (history, bin, edits), so one place is enough. hx_push: only the writer changes the choice.
do $mig$
declare t text; a text;
begin
  t := pg_get_functiondef('public.hx_hidden(text[],text,jsonb,text)'::regprocedure);
  a := 'select coalesce(cardinality(hid),0)>0 and';
  if t ~ '''pick''' or (length(t)-length(replace(t,a,'')))<>length(a) then raise exception 'hx_hidden'; end if;
  t := replace(t,a,'select (col in (''bills'',''spend'') and d is not null and coalesce(d->>''vis'','''')=''pick'' and coalesce(d->>''by'','''')<>mid and not (mid = any(string_to_array(coalesce(d->>''vfor'',''''),'',''))))
   or coalesce(cardinality(hid),0)>0 and');
  execute t;
  t := pg_get_functiondef('public.hx_push(text,jsonb)'::regprocedure);
  a := 'if c=''vehicles'' and owner is not null and owner<>s.mid then';
  if t ~ '066' or (length(t)-length(replace(t,a,'')))<>length(a) then raise exception 'hx_push'; end if;
  t := replace(t,a,'if c in (''bills'',''spend'') and owner is not null and owner<>s.mid then /* 066 */ o := (o - ''vis'' - ''vfor'') || case when cur ? ''vis'' then jsonb_build_object(''vis'',cur->''vis'',''vfor'',coalesce(cur->''vfor'',''""''::jsonb)) else ''{}''::jsonb end; end if;
      '||a);
  execute t;
end $mig$;
