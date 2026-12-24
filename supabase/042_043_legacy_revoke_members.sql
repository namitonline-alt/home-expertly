-- 042 (applied 24 Dec 2026 as homezy_042_revoke_legacy_signup): old sign-up leftovers closed. Roll back: grant execute again.
revoke execute on function public.app_signup(text,text,text) from public, anon, authenticated;
revoke execute on function public.owner_list_users() from public, anon, authenticated;

-- 043 (applied 24 Dec 2026 as homezy_043_members_no_photo_before_login): the pre-login name list carries no photos.
-- Roll back: img = coalesce(d.data->>'img','') with the left join on hx_docs people.
create or replace function public.hx_members(p_code text)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare h uuid;
begin
  select id into h from hx_households where code=upper(trim(p_code));
  if h is null then raise exception 'home code invalid'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'img','') order by m.id)
    from hx_members m where m.household_id=h),'[]'::jsonb);
end $function$;
