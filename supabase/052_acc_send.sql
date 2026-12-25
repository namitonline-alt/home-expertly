-- 052: send a photo with a note from one's own page to people in another group one belongs to.
-- Rimcy 25 Dec 2026: "from my personal folder I can share a medicine photo with a relative in any of my groups".
-- Uses hx_push itself (through a one-call session), so every existing rule of hx_push applies.
-- Unlike hx_acc_open it does NOT end the person's other sessions or notification subscriptions.
create or replace function public.hx_acc_send(p_acc text, p_code text, p_to jsonb, p_text text, p_img text)
returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $function$
declare a uuid; h hx_households; mid text; u timestamptz; t text; ops jsonb := '[]'::jsonb; x text; n int := 0; r jsonb; ms bigint;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(trim(coalesce(p_code,'')));
  if h.id is null or h.gone_at is not null then return jsonb_build_object('error','none'); end if;
  select member_id, until into mid, u from hx_acc_members where account_id=a and household_id=h.id;
  if mid is null then return jsonb_build_object('error','none'); end if;
  if u is not null and u < now() then return jsonb_build_object('error','over'); end if;
  if not exists(select 1 from hx_members where household_id=h.id and id=mid) then return jsonb_build_object('error','gone'); end if;
  if jsonb_typeof(p_to)<>'array' or jsonb_array_length(p_to)<1 or jsonb_array_length(p_to)>10 then return jsonb_build_object('error','to'); end if;
  if length(coalesce(p_text,''))<1 or length(p_text)>600 then return jsonb_build_object('error','text'); end if;
  if p_img is not null and p_img<>'' and (left(p_img,11)<>'data:image/' or length(p_img)>400000) then return jsonb_build_object('error','img'); end if;
  ms := (extract(epoch from clock_timestamp())*1000)::bigint;
  for x in select distinct jsonb_array_elements_text(p_to) loop
    if x=mid or not exists(select 1 from hx_members where household_id=h.id and id=x) then return jsonb_build_object('error','to'); end if;
    ops := ops || jsonb_build_array(jsonb_build_object('c','chat','id','xs'||encode(extensions.gen_random_bytes(8),'hex'),
      'o', jsonb_build_object('by',mid,'to',x,'text',p_text,'ts',ms+n) || case when coalesce(p_img,'')<>'' then jsonb_build_object('img',p_img) else '{}'::jsonb end));
    n := n+1;
  end loop;
  t := 'x'||encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_sessions(token,household_id,member_id) values(t,h.id,mid);
  r := hx_push(t, ops);
  delete from hx_sessions where token=t;
  return jsonb_build_object('ok',coalesce((r->>'ok')::int,0),'skipped',coalesce((r->>'skipped')::int,0),'home_name',hx_home_nm(h.id),'me',mid);
end $function$;
revoke all on function public.hx_acc_send(text,text,jsonb,text,text) from public;
grant execute on function public.hx_acc_send(text,text,jsonb,text,text) to anon, authenticated;
