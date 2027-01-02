-- 064: in a group, what is newly written in its folders (mark hdv) is seen by the writer, the people picked and the Heads.
-- Entries without the mark keep their rules. Private entries, one-to-one chats and own pages are not touched.
-- The three functions are changed in place; every replaced piece must be found exactly once, else nothing changes.
do $mig$
declare t text; k int; d text; c text; m text; h text; ind text; a text; f text;
begin
  for k in 0..1 loop
    if k=0 then f:='hx_doc_vis'; d:='d'; c:='p_col'; m:='p_mid'; h:='hx_is_head(p_hid,p_mid)'; ind:=E'\n        ';
    else f:='hx_pull'; d:='d.data'; c:='d.col'; m:='s.mid'; h:='hd'; ind:=E'\n              '; end if;
    select pg_get_functiondef(p.oid) into strict t from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=f;
    if t ~ 'hdv' then raise exception '% already changed', f; end if;
    a := m||' = any(string_to_array(coalesce('||d||'->>''for'',''''), '','')) or '||d||'->>''by''='||m||')';
    if (length(t)-length(replace(t,a,'')))<>length(a) then raise exception '% 1', f; end if;
    t := replace(t,a,left(a,-1)||' or ('||d||' ? ''hdv'' and '||h||'))');
    a := '('||d||'->>''by''='||m||' or case';
    if (length(t)-length(replace(t,a,'')))<>length(a) then raise exception '% 2', f; end if;
    t := replace(t,a,a||ind||'when '||d||' ? ''hdv'' and '||c||' in (''meds'',''reports'',''hcare'',''tasks'',''vehicles'') and '||h||' then true'
      ||ind||'when '||d||' ? ''hdv'' and '||c||'=''tasks'' then coalesce('||d||'->>''to'',''all'') in (''all'','''','||m||') or (jsonb_typeof('||d||'->''tos'')=''array'' and (('||d||'->''tos'') ? '||m||' or ('||d||'->''tos'') ? ''all''))'
      ||ind||'when '||d||' ? ''hdv'' and '||c||'=''vehicles'' then coalesce('||d||'->>''driver'','''')='||m||' or coalesce('||d||'->>''for'',''all'') in (''all'','''') or '||m||' = any(string_to_array('||d||'->>''for'','',''))');
    foreach a in array array['pshare','rshare'] loop
      a := ''''||a||''',''mshare'','||d||'->>''who'','||m||',true)';
      if (length(t)-length(replace(t,a,'')))<>length(a) then raise exception '% 3', f; end if;
      t := replace(t,a,left(a,-5)||'not ('||d||' ? ''hdv''))');
    end loop;
    if k=1 then
      if t !~ 'hid text\[\]; \nbegin' or position('  hid := hx_hid(s.hid, s.mid);' in t)=0 then raise exception '% 4', f; end if;
      t := replace(t,E'hid text[]; \nbegin',E'hid text[]; hd boolean;\nbegin');
      t := replace(t,'  hid := hx_hid(s.hid, s.mid);','  hid := hx_hid(s.hid, s.mid); hd := hx_is_head(s.hid, s.mid);');
    end if;
    execute t;
  end loop;
  select pg_get_functiondef(p.oid) into strict t from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='hx_push';
  a := '    if octet_length(o::text) > 400000';
  if t ~ 'hdv' or (length(t)-length(replace(t,a,'')))<>length(a) then raise exception 'hx_push'; end if;
  t := replace(t,a,$x$    -- hdv = the Heads may see it. Once there it stays; only the writer may put it on. Who sees a vehicle is the writer's choice too.
    if not isdel and cur is not null and c<>'people' then
      if cur ? 'hdv' then o := o || jsonb_build_object('hdv',cur->'hdv'); elsif owner is distinct from s.mid then o := o - 'hdv'; end if;
      if c='vehicles' and owner is not null and owner<>s.mid then o := (o - 'for') || case when cur ? 'for' then jsonb_build_object('for',cur->'for') else '{}'::jsonb end; end if;
    end if;
$x$||a);
  execute t;
end $mig$;

-- Someone becomes a Head or stops being one: the marked entries are sent again, so a phone gets them or drops them at its next sync.
create or replace function public.hx_head_bump() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  update hx_docs set updated_at=clock_timestamp() where household_id=new.household_id and not deleted and data ? 'hdv';
  return null;
end $$;
revoke all on function public.hx_head_bump() from public, anon, authenticated;
drop trigger if exists hx_head_bump on public.hx_members;
create trigger hx_head_bump after update of adm,fam on public.hx_members for each row when (old.adm is distinct from new.adm or old.fam is distinct from new.fam) execute function public.hx_head_bump();
