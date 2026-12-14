-- Personal vocabulary (notes kind 'vocab') is private to its writer only: not even the main household head sees it.
create or replace function public.hx_pull(p_token text, p_since timestamptz)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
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
      and (s.fam or d.col<>'reports' or coalesce(d.data->>'kind','')<>'bill' or d.data->>'by'=s.mid)
      and (head or d.col<>'chat' or d.deleted or coalesce(d.data->>'to','')='' or d.data->>'to'=s.mid or d.data->>'by'=s.mid)
      and (head or d.col<>'notes' or d.deleted or coalesce(d.data->>'for','all') in ('all','') or d.data->>'for'=s.mid or d.data->>'by'=s.mid)
      and (d.col<>'notes' or d.deleted or coalesce(d.data->>'kind','')<>'vocab' or d.data->>'by'=s.mid)
  ),'[]'::jsonb));
end $function$;

create or replace function public.hx_trash_list(p_token text)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare s record; a boolean;
begin
  select * into s from hx_sess(p_token);
  a := coalesce((select adm from hx_members where household_id=s.hid and id=s.mid),false);
  delete from hx_trash where at < now() - interval '30 days';
  return coalesce((select jsonb_agg(jsonb_build_object('col',t.col,'id',t.id,'data',t.data - 'img' - 'pdf','by',t.by,'at',t.at) order by t.at desc)
    from hx_trash t join hx_docs d on d.household_id=t.household_id and d.col=t.col and d.id=t.id and d.deleted
    where t.household_id=s.hid and (a or t.by=s.mid or t.data->>'by'=s.mid)
      and (s.fam or t.col not in ('bills','spend','team','cfg','petty'))
      and (t.col<>'notes' or coalesce(t.data->>'kind','')<>'vocab' or t.data->>'by'=s.mid)),'[]'::jsonb);
end $function$;
