-- 019 (namit 18 Dec: "jitna secure kar sakte ho karo"): 015 security hardening merged with 016 (no head bypass),
-- personal cfg kinds (lend, shagun, orem, wpay) own only, health problems (hcare prob) via hshare default only-me,
-- plus 018 max 10 members. Part 5 (only creator deletes list items) applied to the live hx_push separately.

alter table hx_members add column if not exists lock_lvl int not null default 0;
create table if not exists hx_login_fail(household_id uuid not null, at timestamptz not null default now());
create index if not exists hx_login_fail_hh on hx_login_fail(household_id, at);
alter table hx_login_fail enable row level security;

CREATE OR REPLACE FUNCTION public.hx_login(p_code text, p_member text, p_pin text)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $function$
declare h uuid; m hx_members; t text; nf int; lv int;
begin
  select id into h from hx_households where code=upper(trim(p_code));
  if h is null then return jsonb_build_object('error','code'); end if;
  delete from hx_login_fail where at < now() - interval '1 day';
  if (select count(*) from hx_login_fail where household_id=h and at > now() - interval '15 minutes') >= 30 then
    return jsonb_build_object('error','lock'); end if;
  select * into m from hx_members where household_id=h and id=p_member;
  if m.id is null then return jsonb_build_object('error','pin'); end if;
  if m.locked_until is not null and m.locked_until > now() then return jsonb_build_object('error','lock'); end if;
  if m.pin_hash <> extensions.crypt(coalesce(p_pin,''), m.pin_hash) then
    insert into hx_login_fail(household_id) values(h);
    nf := m.fails + 1;
    if nf >= 5 then
      lv := m.lock_lvl + 1;
      update hx_members set fails=0, lock_lvl=lv,
        locked_until = now() + case when lv<=1 then interval '5 minutes' when lv=2 then interval '30 minutes' when lv=3 then interval '2 hours' else interval '12 hours' end
        where household_id=h and id=p_member;
    else
      update hx_members set fails=nf where household_id=h and id=p_member;
    end if;
    return jsonb_build_object('error','pin');
  end if;
  update hx_members set fails=0, lock_lvl=0, locked_until=null where household_id=h and id=p_member;
  t := encode(extensions.gen_random_bytes(24),'hex');
  delete from hx_sessions where household_id=h and member_id=p_member; -- one device per person
  delete from hx_push_subs where household_id=h and member_id=p_member;
  insert into hx_sessions(token,household_id,member_id) values(t,h,p_member);
  return jsonb_build_object('token',t,'member',p_member);
end $function$;

-- share check: own docs always; pref v has viewer or 'all'; no pref -> p_def
create or replace function public.hx_secvis(p_hid uuid, p_key text, p_fb text, p_owner text, p_mid text, p_def boolean default true) returns boolean
 language sql stable security definer set search_path to 'public' as $$
  select case when coalesce(p_owner,'')='' or p_owner=p_mid then true else coalesce((
    select (q.data->'v') ? p_mid or (q.data->'v') ? 'all'
      from hx_docs q where q.household_id=p_hid and q.col='prefs' and not q.deleted
       and q.id in (p_key||'_'||p_owner, coalesce(p_fb,'-')||'_'||p_owner)
      order by (q.id=p_key||'_'||p_owner) desc limit 1),p_def) end
$$;

CREATE OR REPLACE FUNCTION public.hx_pull(p_token text, p_since timestamp with time zone)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare s record; nowts timestamptz := clock_timestamp(); 
begin
  select * into s from hx_sess(p_token);
  return jsonb_build_object('now', nowts, 'docs', coalesce((
    select jsonb_agg(case when x.vis then jsonb_build_object('col',x.col,'id',x.id,'deleted',x.deleted,'data',x.data)
                          else jsonb_build_object('col',x.col,'id',x.id,'deleted',true,'data','{}'::jsonb) end)
    from (
     select d.col, d.id, d.deleted,
      case when d.col='people' then (d.data - 'pin') || jsonb_build_object('fam',coalesce(m.fam,false),'adm',coalesce(m.adm,false)) else d.data end as data,
      ( d.deleted or (
        (s.fam or d.col not in ('bills','spend','team','cfg','petty') or (d.col in ('team','petty') and d.data->>'pid'=s.mid))
        and (s.fam or d.col<>'reports' or coalesce(d.data->>'kind','')<>'bill' or d.data->>'by'=s.mid)
        and (d.col<>'reports' or coalesce(d.data->>'priv','')<>'true' or d.data->>'by'=s.mid)
        and (d.col<>'chat' or coalesce(d.data->>'to','')='' or d.data->>'to'=s.mid or d.data->>'by'=s.mid)
        and (d.col<>'notes' or coalesce(d.data->>'for','all') in ('all','') or d.data->>'for'=s.mid
             or s.mid = any(string_to_array(coalesce(d.data->>'for',''), ',')) or d.data->>'by'=s.mid)
        and (d.col<>'notes' or coalesce(d.data->>'priv','')<>'true' or d.data->>'by'=s.mid
             or s.mid = any(string_to_array(coalesce(d.data->>'for',''), ',')))
        and (d.col<>'notes' or coalesce(d.data->>'kind','')<>'mednote' or d.data->>'by'=s.mid)
        and (d.col<>'cfg' or coalesce(d.data->>'kind','') not in ('lend','shagun','orem','wpay') or coalesce(d.data->>'by',s.mid)=s.mid)
        and (d.data->>'by'=s.mid or case
              when d.col='meds' then hx_secvis(s.hid,'mshare',null,d.data->>'who',s.mid,false)
              when d.col='reports' and coalesce(d.data->>'kind','')='medpic' then hx_secvis(s.hid,'pshare','mshare',d.data->>'who',s.mid,true)
              when d.col='reports' and coalesce(d.data->>'kind','')<>'bill' then hx_secvis(s.hid,'rshare','mshare',d.data->>'who',s.mid,true)
              when d.col='hcare' and coalesce(d.data->>'kind','')='prob' then hx_secvis(s.hid,'hshare',null,d.data->>'by',s.mid,false)
              when d.col='hcare' then hx_secvis(s.hid,'dshare',null,d.data->>'by',s.mid,true)
              else true end)
      )) as vis
     from hx_docs d left join hx_members m on d.col='people' and m.household_id=d.household_id and m.id=d.id
     where d.household_id=s.hid
       and d.updated_at > coalesce(p_since,'1970-01-01'::timestamptz) - interval '20 seconds'
    ) x
    where x.vis or coalesce(p_since,'1970-01-01'::timestamptz) > '2000-01-01'::timestamptz
  ),'[]'::jsonb));
end $function$;


-- share prefs: only the owner may write their own; monshare: a head, or someone already in it
create or replace function public.hx_mshare_guard() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.col='prefs' and (new.id like 'mshare\_%' or new.id like 'rshare\_%' or new.id like 'pshare\_%' or new.id like 'dshare\_%' or new.id like 'hshare\_%') then
    if new.updated_by is distinct from substr(new.id,8) then
      if tg_op='UPDATE' then return old; else return null; end if;
    end if;
  end if;
  if new.col='prefs' and new.id='monshare' and new.updated_by is not null then
    if not coalesce((select adm from hx_members where household_id=new.household_id and id=new.updated_by),false)
       and not (tg_op='UPDATE' and coalesce(old.data->'v','[]'::jsonb) ? new.updated_by) then
      if tg_op='UPDATE' then return old; else return null; end if;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists hx_mshare_guard on hx_docs;
create trigger hx_mshare_guard before insert or update on hx_docs for each row execute function hx_mshare_guard();

-- when someone changes a share pref, re-send their docs so other phones add or drop them
create or replace function public.hx_mshare_bump() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.col='prefs' and (new.id like 'mshare\_%' or new.id like 'rshare\_%' or new.id like 'pshare\_%' or new.id like 'dshare\_%' or new.id like 'hshare\_%') then
    update hx_docs set updated_at=clock_timestamp()
     where household_id=new.household_id and not deleted and (
       (col in ('meds','reports') and coalesce(data->>'who','')=substr(new.id,8) and coalesce(data->>'kind','')<>'bill')
       or (col='hcare' and coalesce(data->>'by','')=substr(new.id,8)));
  end if;
  return null;
end $$;
drop trigger if exists hx_mshare_bump on hx_docs;
create trigger hx_mshare_bump after insert or update on hx_docs for each row when (new.col='prefs') execute function hx_mshare_bump();

-- family members can never be removed
create or replace function public.hx_fam_keep() returns trigger language plpgsql as $$
begin
  if old.fam and current_setting('hx.allow_fam_delete', true) is distinct from 'on' then
    raise exception 'family members cannot be removed';
  end if;
  return old;
end $$;
drop trigger if exists hx_fam_keep on hx_members;
create trigger hx_fam_keep before delete on hx_members for each row execute function hx_fam_keep();


-- 018: max 10 people per home (namit 18 Dec)
create or replace function public.hx_members_cap() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if (select count(*) from hx_members where household_id=new.household_id) >= 10 then
    raise exception 'home full: max 10 people';
  end if;
  return new;
end $$;
drop trigger if exists hx_members_cap on hx_members;
create trigger hx_members_cap before insert on hx_members for each row execute function hx_members_cap();

-- re-send private kinds once so phones that cached them earlier drop what they should not see
update hx_docs set updated_at=clock_timestamp() where not deleted and (col in ('meds','hcare')
  or (col='cfg' and coalesce(data->>'kind','') in ('lend','shagun','orem','wpay'))
  or (col='notes' and coalesce(data->>'kind','')='mednote'));
