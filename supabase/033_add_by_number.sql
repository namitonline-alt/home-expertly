-- 033 (23 Dec 2026): a Head adds a person who is already on HomeZy by mobile number; no link needed. Applied to Techno X.
-- It opens a join request in that account's name; the head's phone then finishes it with hx_join_allow, as for a link.
create or replace function hx_join_bynum(p_token text, p_phone text, p_name text, p_days int) returns jsonb
language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record; a uuid; nm text; d int := greatest(0,least(coalesce(p_days,0),365)); rid uuid;
begin
  select * into s from hx_sess(p_token);
  if not hx_is_head(s.hid,s.mid) then return jsonb_build_object('error','head'); end if;
  if exists(select 1 from hx_households where id=s.hid and personal_of is not null) then return jsonb_build_object('error','personal'); end if;
  if hx_acc_ph(p_phone) is null then return jsonb_build_object('error','phone'); end if;
  if (select count(*) from hx_join_reqs where household_id=s.hid and created_at>now()-interval '1 day') >= 40 then return jsonb_build_object('error','busy'); end if;
  select id into a from hx_accounts where phone_hash=hx_acc_ph(p_phone);
  if a is null then return jsonb_build_object('error','noacc'); end if;
  if exists(select 1 from hx_acc_members am join hx_members m on m.household_id=am.household_id and m.id=am.member_id
            where am.account_id=a and am.household_id=s.hid and (am.until is null or am.until>now())) then
    return jsonb_build_object('error','already');
  end if;
  if (select count(*) from hx_members where household_id=s.hid) >= 50 then return jsonb_build_object('error','full'); end if;
  nm := left(nullif(trim(coalesce(p_name,'')),''),40);
  if nm is null then select nullif(name,'') into nm from hx_accounts where id=a; end if;
  if nm is null then return jsonb_build_object('error','name'); end if;
  select id into rid from hx_join_reqs where account_id=a and household_id=s.hid and status='wait' limit 1;
  if rid is null then
    insert into hx_join_reqs(household_id,account_id,name,days,pushed_at) values(s.hid,a,nm,d,now()) returning id into rid;
  else
    update hx_join_reqs set name=nm, days=d where id=rid;
  end if;
  return jsonb_build_object('id',rid,'name',nm,'days',d);
end $$;
grant execute on function hx_join_bynum(text,text,text,int) to anon, authenticated;

-- 034 part: when a head ties an account to an older member of the Home, the extra member that an earlier Allow made for
-- the same account is closed (marked gone; nothing is deleted), so one person is not shown twice.
