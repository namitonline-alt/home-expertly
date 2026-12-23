-- 029 (23 Dec 2026): the account list shows the name the Head gave the Home (prefs "hname"),
-- and hx_acc_attach puts the Home a phone is already inside on its account. Applied to Techno X.
create or replace function hx_acc_list(p_account uuid) returns jsonb language sql security definer set search_path to 'public' as $$
  select coalesce(jsonb_agg(jsonb_build_object('code',h.code,
      'name',coalesce(nullif((select d.data->>'v' from hx_docs d where d.household_id=h.id and d.col='prefs' and d.id='hname' and not d.deleted),''),h.name),
      'member',am.member_id,'me',m.name,
      'personal',h.personal_of is not null,'n',(select count(*) from hx_members x where x.household_id=h.id))
    order by (h.personal_of is not null) desc, am.added_at),'[]'::jsonb)
  from hx_acc_members am join hx_households h on h.id=am.household_id
  join hx_members m on m.household_id=am.household_id and m.id=am.member_id
  where am.account_id=p_account $$;

create or replace function hx_acc_attach(p_acc text, p_token text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare a uuid; s record; cur uuid;
begin
  a := hx_acc_sess(p_acc);
  select * into s from hx_sess(p_token);
  select account_id into cur from hx_acc_members where household_id=s.hid and member_id=s.mid;
  if cur is not null and cur<>a then return jsonb_build_object('error','other'); end if;
  if (select count(*) from hx_acc_members where account_id=a) >= 12 then return jsonb_build_object('error','max'); end if;
  insert into hx_acc_members(account_id,household_id,member_id) values(a,s.hid,s.mid) on conflict do nothing;
  return jsonb_build_object('homes',hx_acc_list(a));
end $$;

revoke all on function hx_acc_list(uuid) from public, anon, authenticated;
grant execute on function hx_acc_attach(text,text) to anon, authenticated;
