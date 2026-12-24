-- 047: trip files. A trip file lives at <home>/trip/<uploader member id>/<random>-<name> (the upload function sets it from the session).
-- It opens only through a live trip entry that names it, was written by that same uploader, and is visible to the asker.
-- Report files: a family member now needs to be able to see the report itself (was: any family member with the path). Non-family: unchanged.
create or replace function public.hx_file_ok(p_hid uuid, p_mid text, p_fam boolean, p_path text) returns boolean
language sql stable security definer set search_path to 'public' as $f$
 select case
  when p_path is null or p_hid is null or left(p_path, length(p_hid::text)+1) <> p_hid::text||'/' then false
  when split_part(p_path,'/',2)='trip' then exists(
    select 1 from hx_docs d where d.household_id=p_hid and d.col='notes' and not d.deleted
      and d.data->>'kind'='tripx' and d.data->>'file'=p_path
      and d.data->>'by'=split_part(p_path,'/',3) and split_part(p_path,'/',3)<>''
      and hx_doc_vis(p_hid,p_mid,coalesce(p_fam,false),'notes',d.data))
  else exists(
    select 1 from hx_docs d where d.household_id=p_hid and d.col='reports' and not d.deleted
      and d.data->>'file'=p_path
      and (d.data->>'who'=p_mid or d.data->>'by'=p_mid
           or (coalesce(p_fam,false) and hx_doc_vis(p_hid,p_mid,true,'reports',d.data))))
 end
$f$;
revoke all on function public.hx_file_ok(uuid,text,boolean,text) from public, anon, authenticated;

create or replace function public.hx_file_auth(p_token text, p_path text default null::text) returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare s record;
begin
  select * into s from hx_sess(p_token);
  if p_path is null then
    return jsonb_build_object('hid',s.hid,'mid',s.mid,'ok',true);
  end if;
  if left(p_path, length(s.hid::text)+1) <> s.hid::text||'/' then
    return jsonb_build_object('ok',false);
  end if;
  return jsonb_build_object('hid',s.hid,'mid',s.mid,'ok', hx_file_ok(s.hid,s.mid,s.fam,p_path));
end $f$;
