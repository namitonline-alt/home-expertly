-- 044: main heads (applied 24 Dec 2026 as homezy_044_main_heads)
-- people doc field main:true. Once a Home has a main head: only main heads make/remove heads and main heads,
-- and other heads cannot change or remove a main head. With no main head, all works as before.
-- Roll back: run the replaces the other way round.
do $t$
declare d text;
begin
 select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n2 on n2.oid=p.pronamespace where n2.nspname='public' and p.proname='hx_push';
 if position($a$cur jsonb; owner text; why text; isnew boolean;$a$ in d)=0 or position($a$      isnew := not exists(select 1 from hx_members where household_id=s.hid and id=i);
$a$ in d)=0 or position($a$adm=case when myadm and i<>s.mid and (o ? 'adm')$a$ in d)=0 or position($a$            case when myadm then coalesce((o->>'adm')::boolean,false) else false end,$a$ in d)=0 then raise exception 'ANCHOR_PUSH'; end if;
 d := replace(d, $a$cur jsonb; owner text; why text; isnew boolean;$a$, $a$cur jsonb; owner text; why text; isnew boolean; mainset boolean; mymain boolean; tmain boolean;$a$);
 d := replace(d, $a$      isnew := not exists(select 1 from hx_members where household_id=s.hid and id=i);
$a$, $a$      isnew := not exists(select 1 from hx_members where household_id=s.hid and id=i);
      mainset := exists(select 1 from hx_docs where household_id=s.hid and col='people' and not deleted and data->>'main'='true');
      mymain := exists(select 1 from hx_docs where household_id=s.hid and col='people' and id=s.mid and not deleted and data->>'main'='true');
      tmain := coalesce(cur->>'main','')='true';
      if mainset and not mymain and i<>s.mid and (tmain or (isdel and coalesce((select m.adm from hx_members m where m.household_id=s.hid and m.id=i),false))) then skipped:=skipped+1; continue; end if;
      if not isdel then
        if (o ? 'main') and jsonb_typeof(o->'main')='boolean' and myadm and (not mainset or mymain) then
          if (o->>'main')='true' then o := o || jsonb_build_object('main',true); else o := o - 'main'; end if;
        else
          o := (o - 'main') || case when tmain then jsonb_build_object('main',true) else '{}'::jsonb end;
        end if;
      end if;
$a$);
 d := replace(d, $a$adm=case when myadm and i<>s.mid and (o ? 'adm')$a$, $a$adm=case when myadm and (not mainset or mymain) and i<>s.mid and (o ? 'adm')$a$);
 d := replace(d, $a$            case when myadm then coalesce((o->>'adm')::boolean,false) else false end,$a$, $a$            case when myadm and (not mainset or mymain) then coalesce((o->>'adm')::boolean,false) else false end,$a$);
 execute d;
end $t$;
