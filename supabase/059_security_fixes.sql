-- 059 (27 Dec 2026): login and privacy fixes. Patches the live functions by exact text; stops if a text is not found once.
create or replace function pg_temp.hx_patch(fn text, a text, b text) returns void language plpgsql as $p$
declare d text; n int;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace x on x.oid=p.pronamespace where x.nspname='public' and p.proname=fn;
  n := (length(d)-length(replace(d,a,'')))/length(a);
  if n is distinct from 1 then raise exception 'patch %: text found % times: %', fn, n, left(a,60); end if;
  execute replace(d,a,b);
end $p$;

-- 1. an id can never carry page code
select pg_temp.hx_patch('hx_push', 'or length(i)>64 then', E'or length(i)>64 or i ~ ''[<>"`\\\\]'' then');

-- 2 + 3 + 5. a login PIN is set by the person, or by a head for a NEW person; no shared starting PIN; nobody changes someone else's PIN
select pg_temp.hx_patch('hx_push', $a$        o := o - 'pin' - 'id';$a$, $b$        o := o - 'pin' - 'id';
        if isnew and (pin='1234' or not hx_is_head(s.hid,s.mid)) then pin := null; end if;
        if not isnew and i<>s.mid then pin := null; end if;$b$);
select pg_temp.hx_patch('hx_push', $a$coalesce(pin,'1234')$a$, $b$coalesce(pin,encode(extensions.gen_random_bytes(12),'hex'))$b$);

-- 7. what is hidden from a person is not changed by that person
select pg_temp.hx_patch('hx_push', $a$      if not myadm then
        if isdel and$a$, $b$      if not isdel and cur is not null and (not myadm or (i=s.mid and mainset and not mymain)) then
        o := (o - 'hideT') || case when cur ? 'hideT' then jsonb_build_object('hideT',cur->'hideT') else '{}'::jsonb end;
      end if;
      if not myadm then
        if isdel and$b$);
select pg_temp.hx_patch('hx_pull', $a$t.data->>'see'=s.mid)))
        and not hx_hidden$a$, $b$t.data->>'see'=s.mid)) and not ('vac' = any(hid)))
        and not hx_hidden$b$);

-- 3. an old starting PIN stops working where nobody has ever come in with it
select pg_temp.hx_patch('hx_login', $a$  update hx_members set fails=0, lock_lvl=0, locked_until=null where household_id=h and id=p_member;$a$, $b$  if p_pin='1234' and not exists(select 1 from hx_acc_members where household_id=h and member_id=p_member)
     and not exists(select 1 from hx_sessions where household_id=h and member_id=p_member) then
    return jsonb_build_object('error','start');
  end if;
  update hx_members set fails=0, lock_lvl=0, locked_until=null where household_id=h and id=p_member;$b$);

-- 4. the lock of a number grows: 15 minutes, 1 hour, 4 hours, then 12 hours
alter table hx_accounts add column if not exists lock_lvl int not null default 0;
select pg_temp.hx_patch('hx_acc_enter', $a$then return jsonb_build_object('error','lock'); end if;$a$,
  $b$then return jsonb_build_object('error','lock','mins',ceil(extract(epoch from a.locked_until-now())/60)::int); end if;$b$);
select pg_temp.hx_patch('hx_acc_enter', $a$locked_until=case when nf>=5 then now()+interval '15 minutes' else locked_until end where$a$,
  $b$lock_lvl=case when nf>=5 then lock_lvl+1 else lock_lvl end, locked_until=case when nf>=5 then now()+case when a.lock_lvl<=0 then interval '15 minutes' when a.lock_lvl=1 then interval '1 hour' when a.lock_lvl=2 then interval '4 hours' else interval '12 hours' end else locked_until end where$b$);
select pg_temp.hx_patch('hx_acc_enter', $a$set fails=0, locked_until=null where$a$, $b$set fails=0, lock_lvl=0, locked_until=null where$b$);

-- 5. a head cannot make a login for someone who has their own number, nor act on a head above them
create or replace function public.hx_login_for(p_hid uuid, p_me text, p_member text) returns text
language sql stable security definer set search_path to 'public' as $f$
  select case
    when p_me=p_member then null
    when exists(select 1 from hx_acc_members where household_id=p_hid and member_id=p_member) then 'own'
    when coalesce((select adm from hx_members where household_id=p_hid and id=p_member),false)
     and exists(select 1 from hx_docs where household_id=p_hid and col='people' and not deleted and data->>'main'='true')
     and not exists(select 1 from hx_docs where household_id=p_hid and col='people' and id=p_me and not deleted and data->>'main'='true') then 'main'
  end $f$;
revoke all on function public.hx_login_for(uuid,text,text) from public, anon, authenticated;
select pg_temp.hx_patch('hx_invite_make', $a$  if m.id is null then return jsonb_build_object('error','member'); end if;$a$, $b$  if m.id is null then return jsonb_build_object('error','member'); end if;
  if hx_login_for(s.hid,s.mid,p_member) is not null then return jsonb_build_object('error',hx_login_for(s.hid,s.mid,p_member)); end if;$b$);
select pg_temp.hx_patch('hx_famlink_make', $a$    if not exists(select 1 from hx_members where household_id=s.hid and id=mid) then continue; end if;$a$, $b$    if not exists(select 1 from hx_members where household_id=s.hid and id=mid) then continue; end if;
    if hx_login_for(s.hid,s.mid,mid) is not null then continue; end if;$b$);
-- a code or link made earlier stops working once the person has their own number
select pg_temp.hx_patch('hx_invite_use', $a$  if m.id is null then return jsonb_build_object('error','none'); end if;$a$, $b$  if m.id is null then return jsonb_build_object('error','none'); end if;
  if i.made_by is distinct from i.member_id and exists(select 1 from hx_acc_members where household_id=i.household_id and member_id=i.member_id) then return jsonb_build_object('error','old'); end if;$b$);
select pg_temp.hx_patch('hx_invite_code', $a$  if m.id is null then return jsonb_build_object('error','none'); end if;$a$, $b$  if m.id is null then return jsonb_build_object('error','none'); end if;
  if i.made_by is distinct from i.member_id and exists(select 1 from hx_acc_members where household_id=h.id and member_id=i.member_id) then return jsonb_build_object('error','code'); end if;$b$);
select pg_temp.hx_patch('hx_famlink_join', $a$  if m.id is null then return jsonb_build_object('error','none'); end if;$a$, $b$  if m.id is null then return jsonb_build_object('error','none'); end if;
  if exists(select 1 from hx_acc_members where household_id=l.household_id and member_id=p.member_id) then return jsonb_build_object('error','old'); end if;$b$);
-- 2. a removed person's unused invitations end with them
select pg_temp.hx_patch('hx_acc_close', $a$  delete from hx_push_subs where household_id=p_hid and member_id=p_mid;$a$, $b$  delete from hx_push_subs where household_id=p_hid and member_id=p_mid;
  delete from hx_invites where household_id=p_hid and member_id=p_mid;
  delete from hx_famlink_people p using hx_famlinks l where p.key_hash=l.key_hash and l.household_id=p_hid and p.member_id=p_mid;
  delete from hx_pre where household_id=p_hid and member_id=p_mid;$b$);

-- 6. deleted private things stay with their owner
select pg_temp.hx_patch('hx_trash_list', $a$(a or t.by=s.mid or t.data->>'by'=s.mid)$a$, $b$((a and (t.col='people' or hx_doc_vis(s.hid,s.mid,s.fam,t.col,t.data))) or t.by=s.mid or t.data->>'by'=s.mid)$b$);
select pg_temp.hx_patch('hx_restore', $a$not (a or t_by=s.mid$a$, $b$not ((a and (p_col='people' or hx_doc_vis(s.hid,s.mid,s.fam,p_col,t_data))) or t_by=s.mid$b$);
