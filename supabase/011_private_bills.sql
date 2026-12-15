-- Private bills/spends (reports.priv = true): only the person who added them gets them in hx_pull.
-- Not even the main household head (adm) or family members see them.
CREATE OR REPLACE FUNCTION public.hx_pull(p_token text, p_since timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s record; nowts timestamptz := clock_timestamp(); head boolean;
begin
  select * into s from hx_sess(p_token);
  head := coalesce((select adm from hx_members where household_id=s.hid and id=s.mid),false);
  return jsonb_build_object('now', nowts, 'docs', coalesce((
    select jsonb_agg(jsonb_build_object('col',d.col,'id',d.id,'deleted',d.deleted,
      'data', case when d.col='people' then (d.data - 'pin') || jsonb_build_object('fam',coalesce(m.fam,false),'adm',coalesce(m.adm,false)) else d.data end))
    from hx_docs d left join hx_members m on d.col='people' and m.household_id=d.household_id and m.id=d.id
    where d.household_id=s.hid
      and d.updated_at > coalesce(p_since,'1970-01-01'::timestamptz) - interval '20 seconds'
      and (s.fam or d.col not in ('bills','spend','team','cfg','petty') or (d.col in ('team','petty') and d.data->>'pid'=s.mid))
      -- medicines + health reports are open to everyone; bill photos (money) stay family-only
      and (s.fam or d.col<>'reports' or coalesce(d.data->>'kind','')<>'bill' or d.data->>'by'=s.mid)
      -- private bills: only the person who added them (no head/family exception)
      and (d.col<>'reports' or coalesce(d.data->>'priv','')<>'true' or d.data->>'by'=s.mid)
      -- private chat: the two people + main household head
      and (head or d.col<>'chat' or d.deleted or coalesce(d.data->>'to','')='' or d.data->>'to'=s.mid or d.data->>'by'=s.mid)
      and (head or d.col<>'notes' or d.deleted or coalesce(d.data->>'for','all') in ('all','') or d.data->>'for'=s.mid or d.data->>'by'=s.mid)
  ),'[]'::jsonb));
end $function$;
