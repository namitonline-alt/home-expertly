-- 050 (24 Dec 2026): a member whose Vacation folder is hidden (people.hideT has "vac") in an ordinary Home
-- no longer receives other people's trip expense lines (tripx). Own lines still come. Trip groups unaffected (049 drops "vac" there).
-- hx_doc_vis, tripx clause: "...t.data->>'see'=p_mid)))" became "...t.data->>'see'=p_mid)) and not ('vac' = any(hx_hid(p_hid,p_mid))))".
-- Way back: reverse that replace.
do $m$
declare d text; a text := $a$t.data->>'see'=p_mid)))$a$; n text := $n$t.data->>'see'=p_mid)) and not ('vac' = any(hx_hid(p_hid,p_mid))))$n$;
begin
 select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace where ns.nspname='public' and p.proname='hx_doc_vis';
 if position($x$'vac' = any(hx_hid(p_hid,p_mid))$x$ in d) > 0 then raise notice '050 already applied'; return; end if;
 if (length(d)-length(replace(d,a,'')))/length(a) <> 1 then raise exception '050: anchor not found exactly once'; end if;
 execute replace(d,a,n);
end $m$;
