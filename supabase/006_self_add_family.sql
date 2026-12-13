-- Phase 1: any member may add their own family/relatives (never with family-folder or manage-people rights);
-- they can edit/remove only the people they added. History + trash rules as before.
CREATE OR REPLACE FUNCTION public.hx_push(p_token text, p_ops jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare s record; op jsonb; c text; i text; o jsonb; isdel boolean; pin text; myadm boolean; ok int := 0; skipped int := 0;
  cols text[] := array['people','team','items','meds','bills','spend','notes','howto','chat','fixes','stock','guests','att','places','sos','shops','cfg','prefs','hcare','reviews','reports','tasks','meals','vehicles','petty'];
  cur jsonb; owner text; why text; isnew boolean;
begin
  select * into s from hx_sess(p_token);
  myadm := coalesce((select adm from hx_members where household_id=s.hid and id=s.mid),false);
  if jsonb_typeof(p_ops)<>'array' then raise exception 'bad ops'; end if;
  for op in select * from jsonb_array_elements(p_ops) loop
    c := op->>'c'; i := op->>'id'; o := coalesce(op->'o','{}'::jsonb); isdel := coalesce((op->>'del')::boolean,false);
    cur := null; owner := null;
    if c is null or i is null or not (c = any(cols)) or length(i)>64 then skipped:=skipped+1; continue; end if;
    if not s.fam and c in ('bills','spend','team','cfg') then skipped:=skipped+1; continue; end if;
    if not s.fam and c='prefs' and i in ('food','region') then skipped:=skipped+1; continue; end if;
    if not s.fam and c='petty' and (coalesce(o->>'pid','')<>s.mid or coalesce(o->>'kind','')<>'spent') and not isdel then skipped:=skipped+1; continue; end if;
    why := nullif(left(coalesce(o->>'_why',''),200),''); o := o - '_why';
    select data into cur from hx_docs where household_id=s.hid and col=c and id=i and not deleted;
    if c<>'people' then
      owner := cur->>'by';
      if isdel and cur is not null then
        if c in ('team','att','vehicles') then skipped:=skipped+1; continue; end if;
        if owner is not null and owner<>s.mid and not (c in ('items','tasks','meals') and myadm) then skipped:=skipped+1; continue; end if;
      end if;
      if not isdel and cur is not null and c in ('reports','howto','reviews','petty') and owner is not null and owner<>s.mid then skipped:=skipped+1; continue; end if;
      if not isdel and cur is not null and owner is not null and coalesce(o->>'by','')<>owner then o := o || jsonb_build_object('by',owner); end if;
    end if;
    if octet_length(o::text) > 400000 then raise exception 'size: item too large (photo too big?)'; end if;
    if c='people' then
      isnew := not exists(select 1 from hx_members where household_id=s.hid and id=i);
      if not myadm then
        if isdel and coalesce(cur->>'addedBy','')<>s.mid then skipped:=skipped+1; continue; end if;
        if not isdel and not isnew and i<>s.mid and coalesce(cur->>'addedBy','')<>s.mid then skipped:=skipped+1; continue; end if;
        if isnew and not isdel then o := o || jsonb_build_object('addedBy',s.mid); end if;
      end if;
      if not isnew and cur is not null and cur ? 'addedBy' and not isdel then o := o || jsonb_build_object('addedBy',cur->>'addedBy'); end if;
      if isdel then
        if i=s.mid then skipped:=skipped+1; continue; end if;
        delete from hx_members where household_id=s.hid and id=i;
        delete from hx_sessions where household_id=s.hid and member_id=i;
      else
        pin := nullif(trim(coalesce(o->>'pin','')),'');
        o := o - 'pin' - 'id';
        if not isnew then
          update hx_members set name=coalesce(nullif(o->>'name',''),name),
            fam=case when myadm and i<>s.mid and (o ? 'fam') then coalesce((o->>'fam')::boolean,false) else fam end,
            adm=case when myadm and i<>s.mid and (o ? 'adm') then coalesce((o->>'adm')::boolean,false) else adm end,
            pin_hash=case when pin is not null then extensions.crypt(pin, extensions.gen_salt('bf')) else pin_hash end
          where household_id=s.hid and id=i;
        else
          insert into hx_members(household_id,id,name,fam,adm,pin_hash)
          values(s.hid,i,coalesce(nullif(o->>'name',''),'?'),
            case when myadm then coalesce((o->>'fam')::boolean,false) else false end,
            case when myadm then coalesce((o->>'adm')::boolean,false) else false end,
            extensions.crypt(coalesce(pin,'1234'), extensions.gen_salt('bf')));
        end if;
        o := o - 'fam' - 'adm';
      end if;
    end if;
    insert into hx_docs(household_id,col,id,data,deleted,updated_at,updated_by)
    values(s.hid,c,i,case when isdel then '{}'::jsonb else o - 'id' end,isdel,clock_timestamp(),s.mid)
    on conflict (household_id,col,id) do update set data=excluded.data, deleted=excluded.deleted, updated_at=excluded.updated_at, updated_by=excluded.updated_by;
    if c not in ('chat','prefs','cfg') then
      if isdel and cur is not null and c<>'people' then
        insert into hx_trash(household_id,col,id,data,by) values(s.hid,c,i,cur,s.mid)
          on conflict (household_id,col,id) do update set data=excluded.data, by=excluded.by, at=clock_timestamp();
      end if;
      if isdel and cur is null then null;
      else
        insert into hx_hist(household_id,col,id,act,by,why,prev)
        values(s.hid,c,i,case when isdel then 'del' when cur is null then 'add' else 'edit' end,s.mid,why,
          case when cur is not null and not isdel then cur - 'img' - 'pdf' - 'photo' else null end);
      end if;
    end if;
    ok:=ok+1;
  end loop;
  return jsonb_build_object('ok',ok,'skipped',skipped);
end $function$;
