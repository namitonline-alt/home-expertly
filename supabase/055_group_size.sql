-- 055: each group has its own size, set by a head (Link Loop point 6). Additive only.
alter table hx_households add column if not exists cap int;

create or replace function public.hx_cap_of(p_hid uuid) returns int
language sql stable security definer set search_path to 'public' as $$
  select coalesce((select cap from hx_households where id=p_hid),
    case when exists(select 1 from hx_docs where household_id=p_hid and col='prefs' and id='triponly' and not deleted) then 50 else 30 end) $$;
revoke all on function public.hx_cap_of(uuid) from public, anon, authenticated;

create or replace function public.hx_members_cap() returns trigger
language plpgsql security definer set search_path to 'public' as $function$
declare cap int := hx_cap_of(new.household_id);
begin
  if (select count(*) from hx_members where household_id=new.household_id) >= cap then
    raise exception 'home full: max % people', cap;
  end if;
  return new;
end $function$;

-- a head sets the size: never below the people already inside, never above 50
create or replace function public.hx_home_cap_set(p_token text, p_n int) returns jsonb
language plpgsql security definer set search_path to 'public' as $function$
declare s record; n int;
begin
  select * into s from hx_sess(p_token);
  if not hx_is_head(s.hid,s.mid) then return jsonb_build_object('error','head'); end if;
  select count(*) into n from hx_members where household_id=s.hid;
  if p_n is null or p_n < greatest(n,2) or p_n > 50 then return jsonb_build_object('error','range','min',greatest(n,2),'max',50); end if;
  update hx_households set cap=p_n where id=s.hid;
  return jsonb_build_object('ok',true,'cap',p_n,'n',n);
end $function$;
grant execute on function public.hx_home_cap_set(text,int) to anon, authenticated;

-- the head's list of waiting people now also says the size and how many are inside
create or replace function public.hx_join_list(p_token text) returns jsonb
language plpgsql security definer set search_path to 'public' as $function$
declare s record;
begin
  select * into s from hx_sess(p_token);
  if not hx_is_head(s.hid,s.mid) then return jsonb_build_object('reqs','[]'::jsonb); end if;
  return jsonb_build_object('cap',hx_cap_of(s.hid),'n',(select count(*) from hx_members where household_id=s.hid),
    'reqs',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'name',r.name,'days',r.days,'at',r.created_at,
      'member',(select p.member_id from hx_pre p join hx_accounts ac on ac.phone_hash=p.phone_hash where ac.id=r.account_id and p.household_id=r.household_id limit 1)) order by r.created_at)
    from hx_join_reqs r where r.household_id=s.hid and r.status='wait' and r.created_at>now()-interval '30 days'),'[]'::jsonb));
end $function$;

-- a full group no longer turns people away: they wait, and the head's Allow is what checks the size
create or replace function public.hx_join_ask(p_acc text, p_key text, p_name text) returns jsonb
language plpgsql security definer set search_path to 'public' as $function$
declare a uuid; l hx_home_links; nm text; c text; pm text; cur text;
begin
  a := hx_acc_sess(p_acc);
  select * into l from hx_home_links where key=left(coalesce(p_key,''),40);
  if l.key is null then return jsonb_build_object('error','none'); end if;
  select code into c from hx_households where id=l.household_id;
  select p.member_id into pm from hx_pre p join hx_accounts ac on ac.phone_hash=p.phone_hash
    where ac.id=a and p.household_id=l.household_id and p.created_at>now()-interval '60 days' limit 1;
  select am.member_id into cur from hx_acc_members am join hx_members m on m.household_id=am.household_id and m.id=am.member_id
    where am.account_id=a and am.household_id=l.household_id and (am.until is null or am.until>now());
  if cur is not null and (pm is null or pm=cur) then
    return jsonb_build_object('already',true,'code',c,'home_name',hx_home_nm(l.household_id));
  end if;
  nm := left(nullif(trim(coalesce(p_name,'')),''),40);
  if nm is null then select nullif(name,'') into nm from hx_accounts where id=a; end if;
  if nm is null then return jsonb_build_object('error','name'); end if;
  update hx_accounts set name=nm where id=a and coalesce(name,'')='';
  if exists(select 1 from hx_join_reqs where account_id=a and household_id=l.household_id and status='wait') then
    update hx_join_reqs set name=nm, days=l.days, created_at=now() where account_id=a and household_id=l.household_id and status='wait';
  else
    if (select count(*) from hx_join_reqs where account_id=a and created_at>now()-interval '1 day') >= 10 then return jsonb_build_object('error','busy'); end if;
    if (select count(*) from hx_join_reqs where household_id=l.household_id and status='wait') >= 50 then return jsonb_build_object('error','busy'); end if;
    insert into hx_join_reqs(household_id,account_id,name,days) values(l.household_id,a,nm,l.days);
  end if;
  return jsonb_build_object('ok',true,'home_name',hx_home_nm(l.household_id));
end $function$;
