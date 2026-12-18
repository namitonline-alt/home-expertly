-- 024 (18 Dec 2026, namit): in a BUSINESS home (prefs htype = work) all heads/family members share
-- the business records (money, clients, staff, monthly costs, client photos) and can add, edit, delete.
-- Staff (non-family) never see money, except the payments made TO them (wpay with pid = them).
-- Deleted cfg items now go to hx_trash too, so they can be restored.
create or replace function public.hx_is_work(p_hid uuid) returns boolean language sql stable security definer set search_path to 'public' as $$
  select exists(select 1 from hx_docs where household_id=p_hid and col='prefs' and id='htype' and not deleted and data->>'v'='work')
$$;
do $mig$
declare src text; n text;
begin
  select pg_get_functiondef('public.hx_push(text,jsonb)'::regprocedure) into src;
  n := replace(src, $a$if owner is not null and owner<>s.mid and c<>'items' then skipped:=skipped+1; continue; end if;$a$,
    $a$if owner is not null and owner<>s.mid and c<>'items' and not (s.fam and hx_is_work(s.hid) and ((c='cfg' and coalesce(cur->>'kind','') in ('wpay','cli','stf','fixx','clin')) or (c='tasks' and coalesce(cur->>'w','') in ('1','true')))) then skipped:=skipped+1; continue; end if;$a$);
  n := replace(n, $a$if c not in ('chat','prefs','cfg') then$a$, $a$if c not in ('chat','prefs') and not (c='cfg' and i='main') then$a$);
  n := replace(n, $a$cur - 'img' - 'pdf' - 'photo'$a$, $a$cur - 'img' - 'pdf' - 'photo' - 'imgs'$a$);
  if n = src or position('hx_is_work' in n)=0 or position($a$c not in ('chat','prefs') and$a$ in n)=0 then raise exception 'hx_push patch did not apply'; end if;
  execute n;
end $mig$;
CREATE OR REPLACE FUNCTION public.hx_pull(p_token text, p_since timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s record; nowts timestamptz := clock_timestamp(); 
begin
  select * into s from hx_sess(p_token);
  return jsonb_build_object('now', nowts, 'docs', coalesce((
    select jsonb_agg(case when x.vis then jsonb_build_object('col',x.col,'id',x.id,'deleted',x.deleted,'data',x.data)
                          else jsonb_build_object('col',x.col,'id',x.id,'deleted',true,'data','{}'::jsonb) end)
    from (
     select d.col, d.id, d.deleted,
      case when d.col='people' then (d.data - 'pin') || jsonb_build_object('fam',coalesce(m.fam,false),'adm',coalesce(m.adm,false)) else d.data end as data,
      ( d.deleted or (
        (s.fam or d.col not in ('bills','spend','team','cfg','petty') or (d.col in ('team','petty') and d.data->>'pid'=s.mid) or (d.col='cfg' and coalesce(d.data->>'kind','')='wpay' and d.data->>'pid'=s.mid))
        and (s.fam or d.col<>'reports' or coalesce(d.data->>'kind','')<>'bill' or d.data->>'by'=s.mid)
        and (d.col<>'reports' or coalesce(d.data->>'priv','')<>'true' or d.data->>'by'=s.mid)
        and (d.col<>'chat' or coalesce(d.data->>'to','')='' or d.data->>'to'=s.mid or d.data->>'by'=s.mid)
        and (d.col<>'notes' or coalesce(d.data->>'for','all') in ('all','') or d.data->>'for'=s.mid
             or s.mid = any(string_to_array(coalesce(d.data->>'for',''), ',')) or d.data->>'by'=s.mid)
        and (d.col<>'notes' or coalesce(d.data->>'priv','')<>'true' or d.data->>'by'=s.mid
             or s.mid = any(string_to_array(coalesce(d.data->>'for',''), ',')))
        and (d.col<>'notes' or coalesce(d.data->>'kind','')<>'mednote' or d.data->>'by'=s.mid)
        and (d.col<>'cfg' or coalesce(d.data->>'kind','') not in ('lend','shagun','orem','wpay','cli','stf','fixx','clin') or coalesce(d.data->>'by',s.mid)=s.mid
             or (s.fam and coalesce(d.data->>'kind','') in ('wpay','cli','stf','fixx','clin') and hx_is_work(s.hid))
             or (coalesce(d.data->>'kind','')='wpay' and d.data->>'pid'=s.mid))
        and (d.col<>'tasks' or coalesce(d.data->>'w','') not in ('1','true') or d.data->>'by'=s.mid or d.data->>'to'=s.mid
             or (jsonb_typeof(d.data->'tos')='array' and (d.data->'tos') ? s.mid) or (s.fam and hx_is_work(s.hid)))
        and (d.data->>'by'=s.mid or case
              when d.col='meds' then hx_secvis(s.hid,'mshare',null,d.data->>'who',s.mid,false)
              when d.col='reports' and coalesce(d.data->>'kind','')='medpic' then hx_secvis(s.hid,'pshare','mshare',d.data->>'who',s.mid,true)
              when d.col='reports' and coalesce(d.data->>'kind','')<>'bill' then hx_secvis(s.hid,'rshare','mshare',d.data->>'who',s.mid,true)
              when d.col='hcare' and coalesce(d.data->>'kind','')='prob' then hx_secvis(s.hid,'hshare',null,d.data->>'by',s.mid,false)
              when d.col='hcare' then hx_secvis(s.hid,'dshare',null,d.data->>'by',s.mid,true)
              else true end)
      )) as vis
     from hx_docs d left join hx_members m on d.col='people' and m.household_id=d.household_id and m.id=d.id
     where d.household_id=s.hid
       and d.updated_at > coalesce(p_since,'1970-01-01'::timestamptz) - interval '20 seconds'
    ) x
    where x.vis or coalesce(p_since,'1970-01-01'::timestamptz) > '2000-01-01'::timestamptz
  ),'[]'::jsonb));
end $function$;
