-- 037 (23 Dec 2026): Rimcy: at most 30 people in any Home.
create or replace function public.hx_members_cap() returns trigger language plpgsql security definer set search_path to 'public' as $function$
begin
  if (select count(*) from hx_members where household_id=new.household_id) >= 30 then
    raise exception 'home full: max 30 people';
  end if;
  return new;
end $function$;
