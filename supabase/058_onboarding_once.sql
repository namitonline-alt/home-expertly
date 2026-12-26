-- 058: the first-time screens (welcome, colour choice, tutorial) are shown once per person.
-- "First time is done" is kept with the account, so a new phone, a new login, an invite link or a new group never shows them again.
-- One new nullable column and one new function. Nothing existing changes.
alter table public.hx_accounts add column if not exists onb_at timestamptz;

create or replace function public.hx_acc_onb(p_acc text, p_set boolean default false) returns jsonb
language plpgsql security definer set search_path to 'public' as $function$
declare a uuid; t timestamptz;
begin
  a := hx_acc_sess(p_acc);
  if coalesce(p_set,false) then
    update hx_accounts set onb_at=coalesce(onb_at,now()) where id=a;
  end if;
  select onb_at into t from hx_accounts where id=a;
  return jsonb_build_object('done', t is not null);
end $function$;
revoke all on function public.hx_acc_onb(text,boolean) from public;
grant execute on function public.hx_acc_onb(text,boolean) to anon, authenticated;
