-- 023 (18 Dec 2026): Home 2 Clients & Staff privacy.
-- cfg kinds cli/stf/fixx/clin are own-only (like lend/shagun/orem/wpay).
-- Staff jobs (tasks with w=1) are sent only to the person who made them and the staff they are given to.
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
        (s.fam or d.col not in ('bills','spend','team','cfg','petty') or (d.col in ('team','petty') and d.data->>'pid'=s.mid))
        and (s.fam or d.col<>'reports' or coalesce(d.data->>'kind','')<>'bill' or d.data->>'by'=s.mid)
        and (d.col<>'reports' or coalesce(d.data->>'priv','')<>'true' or d.data->>'by'=s.mid)
        and (d.col<>'chat' or coalesce(d.data->>'to','')='' or d.data->>'to'=s.mid or d.data->>'by'=s.mid)
        and (d.col<>'notes' or coalesce(d.data->>'for','all') in ('all','') or d.data->>'for'=s.mid
             or s.mid = any(string_to_array(coalesce(d.data->>'for',''), ',')) or d.data->>'by'=s.mid)
        and (d.col<>'notes' or coalesce(d.data->>'priv','')<>'true' or d.data->>'by'=s.mid
             or s.mid = any(string_to_array(coalesce(d.data->>'for',''), ',')))
        and (d.col<>'notes' or coalesce(d.data->>'kind','')<>'mednote' or d.data->>'by'=s.mid)
        and (d.col<>'cfg' or coalesce(d.data->>'kind','') not in ('lend','shagun','orem','wpay','cli','stf','fixx','clin') or coalesce(d.data->>'by',s.mid)=s.mid)
        and (d.col<>'tasks' or coalesce(d.data->>'w','') not in ('1','true') or d.data->>'by'=s.mid or d.data->>'to'=s.mid
             or (jsonb_typeof(d.data->'tos')='array' and (d.data->'tos') ? s.mid))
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
