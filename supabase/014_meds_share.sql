-- 014: medicines page 'who can see', one setting per section (namit 16 Dec):
--   prefs mshare_<pid> = medicines, rshare_<pid> = reports, pshare_<pid> = medicine photos, dshare_<pid> = doctors.
--   v = ['all'] everyone | [] only me | [ids]. No pref = everyone (reports/photos fall back to mshare).
create or replace function public.hx_secvis(p_hid uuid, p_key text, p_fb text, p_owner text, p_mid text) returns boolean
 language sql stable security definer set search_path to 'public' as $$
  select case when coalesce(p_owner,'')='' or p_owner=p_mid then true else coalesce((
    select (q.data->'v') ? p_mid or (q.data->'v') ? 'all'
      from hx_docs q where q.household_id=p_hid and q.col='prefs' and not q.deleted
       and q.id in (p_key||'_'||p_owner, coalesce(p_fb,'-')||'_'||p_owner)
      order by (q.id=p_key||'_'||p_owner) desc limit 1),true) end
$$;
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
      and (s.fam or d.col<>'reports' or coalesce(d.data->>'kind','')<>'bill' or d.data->>'by'=s.mid)
      and (d.col<>'reports' or coalesce(d.data->>'priv','')<>'true' or d.data->>'by'=s.mid)
      and (head or d.col<>'chat' or d.deleted or coalesce(d.data->>'to','')='' or d.data->>'to'=s.mid or d.data->>'by'=s.mid)
      and (head or d.col<>'notes' or d.deleted or coalesce(d.data->>'for','all') in ('all','') or d.data->>'for'=s.mid
           or s.mid = any(string_to_array(coalesce(d.data->>'for',''), ',')) or d.data->>'by'=s.mid)
      and (d.col<>'notes' or d.deleted or coalesce(d.data->>'priv','')<>'true' or d.data->>'by'=s.mid
           or s.mid = any(string_to_array(coalesce(d.data->>'for',''), ',')))
      and (d.deleted or d.data->>'by'=s.mid or case
            when d.col='meds' then hx_secvis(s.hid,'mshare',null,d.data->>'who',s.mid)
            when d.col='reports' and coalesce(d.data->>'kind','')='medpic' then hx_secvis(s.hid,'pshare','mshare',d.data->>'who',s.mid)
            when d.col='reports' and coalesce(d.data->>'kind','')<>'bill' then hx_secvis(s.hid,'rshare','mshare',d.data->>'who',s.mid)
            when d.col='hcare' then hx_secvis(s.hid,'dshare',null,d.data->>'by',s.mid)
            else true end)
  ),'[]'::jsonb));
end $function$;

create or replace function public.hx_mshare_guard() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.col='prefs' and (new.id like 'mshare\_%' or new.id like 'rshare\_%' or new.id like 'pshare\_%' or new.id like 'dshare\_%') then
    if new.updated_by is distinct from substr(new.id,8) then
      if tg_op='UPDATE' then return old; else return null; end if;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists hx_mshare_guard on hx_docs;
create trigger hx_mshare_guard before insert or update on hx_docs for each row execute function hx_mshare_guard();

create or replace function public.hx_mshare_bump() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.col='prefs' and (new.id like 'mshare\_%' or new.id like 'rshare\_%' or new.id like 'pshare\_%' or new.id like 'dshare\_%') then
    update hx_docs set updated_at=clock_timestamp()
     where household_id=new.household_id and not deleted and (
       (col in ('meds','reports') and coalesce(data->>'who','')=substr(new.id,8) and coalesce(data->>'kind','')<>'bill')
       or (col='hcare' and coalesce(data->>'by','')=substr(new.id,8)));
  end if;
  return null;
end $$;
drop trigger if exists hx_mshare_bump on hx_docs;
create trigger hx_mshare_bump after insert or update on hx_docs for each row when (new.col='prefs') execute function hx_mshare_bump();

-- namit 16 Dec: family members (fam access) can never be removed from the app.
create or replace function public.hx_fam_keep() returns trigger language plpgsql as $$
begin
  if old.fam and current_setting('hx.allow_fam_delete', true) is distinct from 'on' then
    raise exception 'family members cannot be removed';
  end if;
  return old;
end $$;
drop trigger if exists hx_fam_keep on hx_members;
create trigger hx_fam_keep before delete on hx_members for each row execute function hx_fam_keep();
