-- 054: a person's own medicine entries can also be kept on their own personal page.
-- Only into the caller's OWN personal page, only as the caller's own member there.
-- Never deletes anything; a "deleted" flag is never copied.
create or replace function public.hx_acc_keep(p_acc text, p_ops jsonb)
returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $function$
declare a uuid; h hx_households; mid text; t text; ops jsonb := '[]'::jsonb; e jsonb; o jsonb; c text; r jsonb;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where personal_of=a and gone_at is null order by created_at limit 1;
  if h.id is null then return jsonb_build_object('error','none'); end if;
  select member_id into mid from hx_acc_members where account_id=a and household_id=h.id;
  if mid is null or not exists(select 1 from hx_members where household_id=h.id and id=mid) then return jsonb_build_object('error','none'); end if;
  if jsonb_typeof(p_ops)<>'array' or jsonb_array_length(p_ops)<1 or jsonb_array_length(p_ops)>10 then return jsonb_build_object('error','ops'); end if;
  for e in select * from jsonb_array_elements(p_ops) loop
    c := e->>'c'; o := e->'o';
    if c not in ('meds','reports','hcare') or jsonb_typeof(o)<>'object' or length(coalesce(e->>'id',''))<1 or length(e->>'id')>40 then return jsonb_build_object('error','ops'); end if;
    if c='reports' and coalesce(o->>'kind','')<>'medpic' then return jsonb_build_object('error','ops'); end if;
    if c='hcare' and coalesce(o->>'kind','') not in ('doc','chem','prob') then return jsonb_build_object('error','ops'); end if;
    if length(o::text)>700000 then return jsonb_build_object('error','big'); end if;
    -- the phone writes its own member id as "@me"; here it becomes the member id on the personal page
    o := replace(o::text,'"@me"',to_json(mid)::text)::jsonb;
    o := (o - 'deleted' - 'id') || jsonb_build_object('by',mid);
    if c in ('meds','reports') then o := o || jsonb_build_object('who',mid); end if;
    ops := ops || jsonb_build_array(jsonb_build_object('c',c,'id',e->>'id','o',o));
  end loop;
  t := 'x'||encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_sessions(token,household_id,member_id) values(t,h.id,mid);
  r := hx_push(t, ops);
  delete from hx_sessions where token=t;
  return jsonb_build_object('ok',coalesce((r->>'ok')::int,0),'skipped',coalesce((r->>'skipped')::int,0));
end $function$;
revoke all on function public.hx_acc_keep(text,jsonb) from public;
grant execute on function public.hx_acc_keep(text,jsonb) to anon, authenticated;
