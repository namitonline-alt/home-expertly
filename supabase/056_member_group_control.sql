-- 056: member and group control (her command 26 Dec 1:19 PM IST). No table changes.
-- a deleted group is closed for everyone at once
create or replace function public.hx_sess(p_token text, OUT hid uuid, OUT mid text, OUT fam boolean)
 returns record language plpgsql security definer set search_path to 'public' as $function$
begin
  select s.household_id, s.member_id, m.fam into hid, mid, fam
  from hx_sessions s join hx_members m on m.household_id=s.household_id and m.id=s.member_id
  join hx_households h on h.id=s.household_id
  where s.token=p_token and s.last_seen > now() - interval '180 days' and h.gone_at is null;
  if hid is null then raise exception 'session expired'; end if;
  update hx_sessions set last_seen=now() where token=p_token and last_seen < now() - interval '1 hour';
end $function$;

-- a head deletes any group (not a personal page); it can never be brought back
create or replace function public.hx_acc_tripgone(p_acc text, p_code text, p_on boolean)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare a uuid; h hx_households; mid text;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(trim(coalesce(p_code,'')));
  if h.id is null or h.personal_of is not null then return jsonb_build_object('error','none'); end if;
  select member_id into mid from hx_acc_members where account_id=a and household_id=h.id and (until is null or until>now());
  if mid is null then return jsonb_build_object('error','none'); end if;
  if not hx_is_head(h.id,mid) then return jsonb_build_object('error','head'); end if;
  if not coalesce(p_on,false) then return jsonb_build_object('error','never'); end if;
  if h.gone_at is null then update hx_households set gone_at=now(), gone_by=mid where id=h.id; end if;
  return jsonb_build_object('ok',true,'homes',hx_acc_list(a));
end $function$;

-- a link to a deleted group no longer works
create or replace function public.hx_join_peek(p_key text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare l hx_home_links;
begin
  select * into l from hx_home_links where key=left(coalesce(p_key,''),40);
  if l.key is null or exists(select 1 from hx_households where id=l.household_id and gone_at is not null) then return jsonb_build_object('error','none'); end if;
  return jsonb_build_object('home_name',hx_home_nm(l.household_id),'days',l.days);
end $function$;

-- the groups I and one member of this group are both in (only my own groups are ever named)
create or replace function public.hx_acc_common(p_acc text, p_code text, p_member text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare a uuid; h hx_households; me text; t uuid;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(trim(coalesce(p_code,''))) and gone_at is null;
  if h.id is null then return jsonb_build_object('error','none'); end if;
  select member_id into me from hx_acc_members where account_id=a and household_id=h.id and (until is null or until>now());
  if me is null or not exists(select 1 from hx_members where household_id=h.id and id=p_member) then return jsonb_build_object('error','none'); end if;
  select account_id into t from hx_acc_members where household_id=h.id and member_id=p_member and (until is null or until>now());
  if t is null then
    return jsonb_build_object('groups',jsonb_build_array(jsonb_build_object('code',h.code,'name',hx_home_nm(h.id),'head',hx_is_head(h.id,me),'thead',hx_is_head(h.id,p_member),'acc',false)));
  end if;
  return jsonb_build_object('groups',coalesce((select jsonb_agg(jsonb_build_object('code',g.code,'name',hx_home_nm(g.id),
      'head',hx_is_head(g.id,m1.member_id),'thead',hx_is_head(g.id,m2.member_id),'acc',true) order by (g.id=h.id) desc, m1.added_at)
    from hx_acc_members m1 join hx_acc_members m2 on m2.household_id=m1.household_id and m2.account_id=t
    join hx_households g on g.id=m1.household_id
    where m1.account_id=a and (m1.until is null or m1.until>now()) and (m2.until is null or m2.until>now())
      and g.gone_at is null and g.personal_of is null),'[]'::jsonb));
end $function$;
grant execute on function public.hx_acc_common(text,text,text) to anon, authenticated;

-- a head removes that member from the chosen groups; only groups where the caller is head, never another head, never oneself
create or replace function public.hx_acc_remove(p_acc text, p_code text, p_member text, p_codes text[])
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare a uuid; h hx_households; me text; t uuid; c text; g hx_households; gm text; tm text; done jsonb := '[]'::jsonb; skip jsonb := '[]'::jsonb;
begin
  a := hx_acc_sess(p_acc);
  select * into h from hx_households where code=upper(trim(coalesce(p_code,''))) and gone_at is null;
  if h.id is null then return jsonb_build_object('error','none'); end if;
  select member_id into me from hx_acc_members where account_id=a and household_id=h.id and (until is null or until>now());
  if me is null or p_member is null or p_member=me or not exists(select 1 from hx_members where household_id=h.id and id=p_member) then return jsonb_build_object('error','none'); end if;
  select account_id into t from hx_acc_members where household_id=h.id and member_id=p_member and (until is null or until>now());
  if t = a then return jsonb_build_object('error','none'); end if;
  foreach c in array coalesce(p_codes[1:60],'{}'::text[]) loop
    select * into g from hx_households where code=upper(trim(coalesce(c,''))) and gone_at is null and personal_of is null;
    gm := null; tm := null;
    if g.id is not null then
      select member_id into gm from hx_acc_members where account_id=a and household_id=g.id and (until is null or until>now());
      if t is not null then select member_id into tm from hx_acc_members where account_id=t and household_id=g.id;
      elsif g.id=h.id then tm := p_member; end if;
    end if;
    if g.id is null or gm is null or tm is null or tm=gm or not hx_is_head(g.id,gm) or hx_is_head(g.id,tm) then
      skip := skip || to_jsonb(upper(trim(coalesce(c,''))));
    else
      perform hx_acc_close(g.id,tm);
      done := done || to_jsonb(g.code);
    end if;
  end loop;
  return jsonb_build_object('ok',true,'done',done,'skip',skip);
end $function$;
grant execute on function public.hx_acc_remove(text,text,text,text[]) to anon, authenticated;
