-- Tijori (private valuables) for "Where kept": only the owner (with a vault PIN) or a trusted person
-- after an emergency request that the owner did not refuse within the waiting days.
create table if not exists hx_vault (household_id uuid not null, owner text not null, id text not null, data jsonb not null default '{}', updated_at timestamptz not null default now(), primary key(household_id,owner,id));
create table if not exists hx_vault_cfg (household_id uuid not null, owner text not null, pin_hash text, nominees text[] not null default '{}', wait_days int not null default 3, primary key(household_id,owner));
create table if not exists hx_vault_req (household_id uuid not null, owner text not null, nominee text not null, asked_at timestamptz not null default now(), status text not null default 'pending', decided_at timestamptz, primary key(household_id,owner,nominee));
create table if not exists hx_vault_log (household_id uuid not null, owner text not null, who text not null, act text not null, at timestamptz not null default now());
alter table hx_vault enable row level security; alter table hx_vault_cfg enable row level security; alter table hx_vault_req enable row level security; alter table hx_vault_log enable row level security;
revoke all on hx_vault, hx_vault_cfg, hx_vault_req, hx_vault_log from anon, authenticated;

create or replace function public.hx_vault_open(s_hid uuid, p_owner text, p_me text) returns boolean language sql stable security definer set search_path to 'public' as $$
  select exists(select 1 from hx_vault_cfg c join hx_vault_req r on r.household_id=c.household_id and r.owner=c.owner and r.nominee=p_me
    where c.household_id=s_hid and c.owner=p_owner and p_me = any(c.nominees)
      and (r.status='granted' or (r.status='pending' and r.asked_at + make_interval(days=>c.wait_days) < now())))
$$;
revoke all on function public.hx_vault_open(uuid,text,text) from anon, authenticated;

-- status: my own setup + requests to me + people who trust me (no contents)
create or replace function public.hx_vault_status(p_token text) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare s record; c record;
begin
  select * into s from hx_sess(p_token);
  select * into c from hx_vault_cfg where household_id=s.hid and owner=s.mid;
  return jsonb_build_object(
    'pin', c.pin_hash is not null, 'nominees', coalesce(to_jsonb(c.nominees),'[]'), 'wait', coalesce(c.wait_days,3),
    'count', (select count(*) from hx_vault where household_id=s.hid and owner=s.mid),
    'asks', coalesce((select jsonb_agg(jsonb_build_object('nominee',nominee,'at',asked_at,'status',status)) from hx_vault_req where household_id=s.hid and owner=s.mid),'[]'),
    'trusts', coalesce((select jsonb_agg(jsonb_build_object('owner',x.owner,'wait',x.wait_days,'status',r.status,'at',r.asked_at,'open',hx_vault_open(s.hid,x.owner,s.mid)))
       from hx_vault_cfg x left join hx_vault_req r on r.household_id=x.household_id and r.owner=x.owner and r.nominee=s.mid
       where x.household_id=s.hid and s.mid = any(x.nominees) and x.owner<>s.mid),'[]'));
end $$;

-- set or change vault PIN: needs the old vault PIN, or the person's own login PIN (if forgotten)
create or replace function public.hx_vault_setpin(p_token text, p_old text, p_new text) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record; c record; okp boolean;
begin
  select * into s from hx_sess(p_token);
  if p_new !~ '^[0-9]{4,6}$' then raise exception 'PIN must be 4-6 digits'; end if;
  select * into c from hx_vault_cfg where household_id=s.hid and owner=s.mid;
  okp := c.pin_hash is null
    or extensions.crypt(coalesce(p_old,''), c.pin_hash)=c.pin_hash
    or exists(select 1 from hx_members m where m.household_id=s.hid and m.id=s.mid and extensions.crypt(coalesce(p_old,''), m.pin_hash)=m.pin_hash);
  if not okp then raise exception 'wrong PIN'; end if;
  insert into hx_vault_cfg(household_id,owner,pin_hash) values(s.hid,s.mid,extensions.crypt(p_new, extensions.gen_salt('bf')))
    on conflict (household_id,owner) do update set pin_hash=excluded.pin_hash;
  insert into hx_vault_log(household_id,owner,who,act) values(s.hid,s.mid,s.mid,'pin');
  return jsonb_build_object('ok',true);
end $$;

create or replace function public.hx_vault_pinok(s_hid uuid, s_mid text, p_pin text) returns boolean language sql stable security definer set search_path to 'public','extensions' as $$
  select exists(select 1 from hx_vault_cfg c where c.household_id=s_hid and c.owner=s_mid and c.pin_hash is not null and extensions.crypt(coalesce(p_pin,''),c.pin_hash)=c.pin_hash)
$$;
revoke all on function public.hx_vault_pinok(uuid,text,text) from anon, authenticated;

-- read: own (PIN) or someone's whose emergency access opened for me (no PIN, read-only, logged)
create or replace function public.hx_vault_get(p_token text, p_pin text, p_owner text) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record; o text;
begin
  select * into s from hx_sess(p_token);
  o := coalesce(nullif(p_owner,''), s.mid);
  if o=s.mid then
    if not hx_vault_pinok(s.hid,s.mid,p_pin) then raise exception 'wrong PIN'; end if;
  else
    if not hx_vault_open(s.hid,o,s.mid) then raise exception 'not allowed'; end if;
    insert into hx_vault_log(household_id,owner,who,act) values(s.hid,o,s.mid,'read');
  end if;
  return coalesce((select jsonb_agg(data || jsonb_build_object('id',id,'ts',extract(epoch from updated_at)*1000) order by updated_at desc) from hx_vault where household_id=s.hid and owner=o),'[]');
end $$;

-- write own items (PIN each time); p_del deletes
create or replace function public.hx_vault_put(p_token text, p_pin text, p_id text, p_data jsonb, p_del boolean) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record;
begin
  select * into s from hx_sess(p_token);
  if not hx_vault_pinok(s.hid,s.mid,p_pin) then raise exception 'wrong PIN'; end if;
  if p_id is null or length(p_id)>64 then raise exception 'bad id'; end if;
  if coalesce(p_del,false) then delete from hx_vault where household_id=s.hid and owner=s.mid and id=p_id;
  else
    if octet_length(p_data::text) > 400000 then raise exception 'size: item too large (photo too big?)'; end if;
    insert into hx_vault(household_id,owner,id,data,updated_at) values(s.hid,s.mid,p_id,p_data - 'id' - 'ts',now())
      on conflict (household_id,owner,id) do update set data=excluded.data, updated_at=now();
  end if;
  return jsonb_build_object('ok',true);
end $$;

-- trusted people + waiting days (PIN)
create or replace function public.hx_vault_trust(p_token text, p_pin text, p_nominees text[], p_wait int) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record; n text[];
begin
  select * into s from hx_sess(p_token);
  if not hx_vault_pinok(s.hid,s.mid,p_pin) then raise exception 'wrong PIN'; end if;
  select coalesce(array_agg(x),'{}') into n from (select distinct x from unnest(coalesce(p_nominees,'{}')) x where x<>s.mid and exists(select 1 from hx_members m where m.household_id=s.hid and m.id=x) limit 2) t;
  update hx_vault_cfg set nominees=n, wait_days=greatest(1,least(30,coalesce(p_wait,3))) where household_id=s.hid and owner=s.mid;
  delete from hx_vault_req where household_id=s.hid and owner=s.mid and not (nominee = any(n));
  return jsonb_build_object('ok',true,'nominees',to_jsonb(n));
end $$;

-- a trusted person asks for emergency access; the owner gets a private chat message
create or replace function public.hx_vault_ask(p_token text, p_owner text) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare s record; c record; nm text;
begin
  select * into s from hx_sess(p_token);
  select * into c from hx_vault_cfg where household_id=s.hid and owner=p_owner;
  if c is null or not (s.mid = any(c.nominees)) then raise exception 'not allowed'; end if;
  insert into hx_vault_req(household_id,owner,nominee,asked_at,status) values(s.hid,p_owner,s.mid,now(),'pending')
    on conflict (household_id,owner,nominee) do update set asked_at=case when hx_vault_req.status='pending' then hx_vault_req.asked_at else now() end, status=case when hx_vault_req.status='granted' then 'granted' else 'pending' end, decided_at=null;
  select name into nm from hx_members where household_id=s.hid and id=s.mid;
  insert into hx_docs(household_id,col,id,data,deleted,updated_at,updated_by) values(s.hid,'chat','va'||substr(md5(random()::text),1,10),
    jsonb_build_object('by',s.mid,'to',p_owner,'ts',(extract(epoch from now())*1000)::bigint,'vault',true,
      'text','🔐 '||coalesce(nm,'')||' asked for emergency access to your Tijori. It opens for them in '||c.wait_days||' days unless you refuse. Open 📍 Where kept › 🔐 Tijori to refuse or allow.'),false,now(),s.mid);
  insert into hx_vault_log(household_id,owner,who,act) values(s.hid,p_owner,s.mid,'ask');
  return jsonb_build_object('ok',true,'wait',c.wait_days);
end $$;

-- owner answers a request (PIN): allow now or refuse
create or replace function public.hx_vault_answer(p_token text, p_pin text, p_nominee text, p_allow boolean) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record;
begin
  select * into s from hx_sess(p_token);
  if not hx_vault_pinok(s.hid,s.mid,p_pin) then raise exception 'wrong PIN'; end if;
  update hx_vault_req set status=case when p_allow then 'granted' else 'denied' end, decided_at=now() where household_id=s.hid and owner=s.mid and nominee=p_nominee;
  insert into hx_vault_log(household_id,owner,who,act) values(s.hid,s.mid,s.mid,case when p_allow then 'allow:' else 'deny:' end||p_nominee);
  return jsonb_build_object('ok',true);
end $$;

-- who opened my Tijori (owner, PIN)
create or replace function public.hx_vault_logs(p_token text, p_pin text) returns jsonb language plpgsql security definer set search_path to 'public','extensions' as $$
declare s record;
begin
  select * into s from hx_sess(p_token);
  if not hx_vault_pinok(s.hid,s.mid,p_pin) then raise exception 'wrong PIN'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('who',who,'act',act,'at',at) order by at desc) from (select * from hx_vault_log where household_id=s.hid and owner=s.mid order by at desc limit 30) t),'[]');
end $$;

grant execute on function public.hx_vault_status(text), public.hx_vault_setpin(text,text,text), public.hx_vault_get(text,text,text), public.hx_vault_put(text,text,text,jsonb,boolean), public.hx_vault_trust(text,text,text[],int), public.hx_vault_ask(text,text), public.hx_vault_answer(text,text,text,boolean), public.hx_vault_logs(text,text) to anon, authenticated;

-- also make saved vocabulary words private to the writer (from 009, which was not applied live)
create or replace function public.hx_pull(p_token text, p_since timestamptz)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare s record; nowts timestamptz := clock_timestamp(); head boolean;
begin
  select * into s from hx_sess(p_token);
  head := coalesce((select adm from hx_members where household_id=s.hid and id=s.mid),false);
  return jsonb_build_object('now', nowts, 'docs', coalesce((
    select jsonb_agg(jsonb_build_object('col',d.col,'id',d.id,'deleted',d.deleted,
      'data', case when d.col='people' then (d.data - 'pin') || jsonb_build_object('fam',coalesce(m.fam,false),'adm',coalesce(m.adm,false)) else d.data end))
    from hx_docs d left join hx_members m on d.col='people' and m.household_id=d.household_id and m.id=d.id
    where d.household_id=s.hid
      and d.updated_at > coalesce(p_since,'1970-01-01'::timestamptz) - interval '20 seconds'
      and (s.fam or d.col not in ('bills','spend','team','cfg','petty') or (d.col in ('team','petty') and d.data->>'pid'=s.mid))
      and (s.fam or d.col<>'reports' or coalesce(d.data->>'kind','')<>'bill' or d.data->>'by'=s.mid)
      and (head or d.col<>'chat' or d.deleted or coalesce(d.data->>'to','')='' or d.data->>'to'=s.mid or d.data->>'by'=s.mid)
      and (head or d.col<>'notes' or d.deleted or coalesce(d.data->>'for','all') in ('all','') or d.data->>'for'=s.mid or d.data->>'by'=s.mid)
      and (d.col<>'notes' or d.deleted or coalesce(d.data->>'kind','')<>'vocab' or d.data->>'by'=s.mid)
  ),'[]'::jsonb));
end $function$;
