-- 025 security fixes (20 Dec 2026, namit "Yes, fix all of them")
-- 1) history: old versions only for docs (and versions) you are allowed to see
-- 2) edits of someone else's entry can't change who sees it, can't rewrite chats or private notes
-- 3) a wrong PIN locks only that phone, not the person everywhere
-- 4) legacy "plush" sign-up functions closed
-- 5) member photos only for phones already logged in to that home
-- 6) sign-up limit per network, push rate limit

create or replace function public.hx_doc_vis(p_hid uuid, p_mid text, p_fam boolean, p_col text, d jsonb)
returns boolean language sql stable security definer set search_path to 'public' as $$
 select d is not null and (
  (p_fam or (p_col='cfg' and coalesce(d->>'kind','') in ('wfold','wfn') and p_mid = any(string_to_array(coalesce(d->>'vfor',''),','))) or p_col not in ('bills','spend','team','cfg','petty') or (p_col in ('team','petty') and d->>'pid'=p_mid) or (p_col='cfg' and coalesce(d->>'kind','')='wpay' and d->>'pid'=p_mid))
  and (p_fam or p_col<>'reports' or coalesce(d->>'kind','')<>'bill' or d->>'by'=p_mid)
  and (p_col<>'reports' or coalesce(d->>'priv','')<>'true' or d->>'by'=p_mid)
  and (p_col<>'chat' or coalesce(d->>'to','')='' or d->>'to'=p_mid or d->>'by'=p_mid)
  and (p_col<>'notes' or coalesce(d->>'for','all') in ('all','') or d->>'for'=p_mid
       or p_mid = any(string_to_array(coalesce(d->>'for',''), ',')) or d->>'by'=p_mid)
  and (p_col<>'notes' or coalesce(d->>'priv','')<>'true' or d->>'by'=p_mid
       or p_mid = any(string_to_array(coalesce(d->>'for',''), ',')))
  and (p_col<>'notes' or coalesce(d->>'kind','')<>'mednote' or d->>'by'=p_mid)
  and (p_col<>'cfg' or coalesce(d->>'kind','') not in ('lend','shagun','orem','wpay','cli','stf','fixx','clin','wfold','wfn') or coalesce(d->>'by',p_mid)=p_mid
       or (coalesce(d->>'kind','') in ('wfold','wfn') and ((p_fam and coalesce(d->>'vis','heads')='heads') or p_mid = any(string_to_array(coalesce(d->>'vfor',''),','))))
       or (coalesce(d->>'kind','') in ('lend','shagun') and (coalesce(d->>'vis','')='all' or p_mid = any(string_to_array(coalesce(d->>'vfor',''),','))))
       or (p_fam and coalesce(d->>'kind','') in ('wpay','cli','stf','fixx','clin') and hx_is_work(p_hid))
       or (coalesce(d->>'kind','')='wpay' and d->>'pid'=p_mid))
  and (p_col<>'tasks' or coalesce(d->>'w','') not in ('1','true') or d->>'by'=p_mid or d->>'to'=p_mid
       or (jsonb_typeof(d->'tos')='array' and (d->'tos') ? p_mid) or (p_fam and hx_is_work(p_hid)))
  and (d->>'by'=p_mid or case
        when p_col='meds' then hx_secvis(p_hid,'mshare',null,d->>'who',p_mid,false)
        when p_col='reports' and coalesce(d->>'kind','')='medpic' then hx_secvis(p_hid,'pshare','mshare',d->>'who',p_mid,true)
        when p_col='reports' and coalesce(d->>'kind','')<>'bill' then hx_secvis(p_hid,'rshare','mshare',d->>'who',p_mid,true)
        when p_col='hcare' and coalesce(d->>'kind','')='prob' then hx_secvis(p_hid,'hshare',null,d->>'by',p_mid,false)
        when p_col='hcare' then hx_secvis(p_hid,'dshare',null,d->>'by',p_mid,true)
        else true end))
$$;
revoke all on function public.hx_doc_vis(uuid,text,boolean,text,jsonb) from public, anon, authenticated;

create or replace function public.hx_hist_get(p_token text, p_col text, p_id text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare s record; cur jsonb;
begin
  select * into s from hx_sess(p_token);
  select case when deleted then null else data end into cur from hx_docs where household_id=s.hid and col=p_col and id=p_id;
  if cur is null then select data into cur from hx_trash where household_id=s.hid and col=p_col and id=p_id; end if;
  if cur is null or not hx_doc_vis(s.hid,s.mid,s.fam,p_col,cur) then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('act',act,'by',by,'at',at,'why',why,
      'prev',case when prev is not null and hx_doc_vis(s.hid,s.mid,s.fam,p_col,prev) then prev else null end) order by at)
    from hx_hist where household_id=s.hid and col=p_col and id=p_id),'[]'::jsonb);
end $$;

create or replace function public.hx_push(p_token text, p_ops jsonb)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $function$
declare s record; op jsonb; c text; i text; o jsonb; isdel boolean; pin text; myadm boolean; ok int := 0; skipped int := 0;
  cols text[] := array['people','team','items','meds','bills','spend','notes','howto','chat','fixes','stock','guests','att','places','sos','shops','cfg','prefs','hcare','reviews','reports','tasks','meals','vehicles','petty'];
  cur jsonb; owner text; why text; isnew boolean; k text; workshare boolean;
begin
  select * into s from hx_sess(p_token);
  myadm := coalesce((select adm from hx_members where household_id=s.hid and id=s.mid),false);
  if jsonb_typeof(p_ops)<>'array' then raise exception 'bad ops'; end if;
  for op in select * from jsonb_array_elements(p_ops) loop
    c := op->>'c'; i := op->>'id'; o := coalesce(op->'o','{}'::jsonb); isdel := coalesce((op->>'del')::boolean,false);
    cur := null; owner := null;
    if c is null or i is null or not (c = any(cols)) or length(i)>64 then skipped:=skipped+1; continue; end if;
    if jsonb_typeof(o)<>'object' then skipped:=skipped+1; continue; end if;
    if not s.fam and c in ('bills','spend','team','cfg') then skipped:=skipped+1; continue; end if;
    if not s.fam and c='prefs' and i in ('food','region') then skipped:=skipped+1; continue; end if;
    if not s.fam and c='petty' and (coalesce(o->>'pid','')<>s.mid or coalesce(o->>'kind','')<>'spent') and not isdel then skipped:=skipped+1; continue; end if;
    why := nullif(left(coalesce(o->>'_why',''),200),''); o := o - '_why';
    select data into cur from hx_docs where household_id=s.hid and col=c and id=i and not deleted;
    if c<>'people' then
      owner := cur->>'by';
      workshare := s.fam and hx_is_work(s.hid) and cur is not null and ((c='cfg' and coalesce(cur->>'kind','') in ('wpay','cli','stf','fixx','clin','wfold','wfn','qrep')) or (c='tasks' and coalesce(cur->>'w','') in ('1','true')));
      if isdel and cur is not null then
        if c in ('team','att','vehicles') then skipped:=skipped+1; continue; end if;
        if owner is not null and owner<>s.mid and c<>'items' and not workshare and not (myadm and coalesce(cur->>'priv','')<>'true' and not (c='cfg' and coalesce(cur->>'kind','') in ('lend','shagun','orem','vault'))) then skipped:=skipped+1; continue; end if;
      end if;
      if not isdel and cur is not null and c in ('reports','howto','reviews','petty') and owner is not null and owner<>s.mid and not (myadm and coalesce(cur->>'priv','')<>'true') then skipped:=skipped+1; continue; end if;
      -- SECURITY 025: someone else's entry
      if not isdel and cur is not null and owner is not null and owner<>s.mid then
        -- a chat message can only be changed by the person who wrote it
        if c='chat' then skipped:=skipped+1; continue; end if;
        -- an entry you can't see can't be changed
        if not hx_doc_vis(s.hid,s.mid,s.fam,c,cur) then skipped:=skipped+1; continue; end if;
        if not workshare then
          -- who-can-see fields always stay as the writer set them
          foreach k in array array['for','priv','to','vis','vfor','who','pid','kind','w'] loop
            if c='tasks' and s.fam and k='to' then continue; end if;
            if cur ? k then o := o || jsonb_build_object(k, cur->k); else o := o - k; end if;
          end loop;
          if c<>'tasks' or not s.fam then
            if cur ? 'tos' then o := o || jsonb_build_object('tos', cur->'tos'); else o := o - 'tos'; end if;
          end if;
          -- personal notes (messages from the heart, medicine/voice notes, private notes): others may only mark seen / forwarded
          if c='notes' and (coalesce(cur->>'priv','')='true' or coalesce(cur->>'kind','') in ('hrm','hrcfg','mednote','vnote','lnote','msg')) then
            o := cur || coalesce((select jsonb_object_agg(key,value) from jsonb_each(o) where key in ('seen','fwd')),'{}'::jsonb);
          end if;
        end if;
      end if;
      if not isdel and cur is not null and owner is not null and coalesce(o->>'by','')<>owner then o := o || jsonb_build_object('by',owner); end if;
      -- a new entry is always written in your own name
      if not isdel and cur is null and c not in ('prefs') and o ? 'by' and coalesce(o->>'by','')<>s.mid and not exists(select 1 from hx_docs where household_id=s.hid and col=c and id=i) then
        o := o || jsonb_build_object('by',s.mid);
      end if;
    end if;
    if octet_length(o::text) > 400000 then raise exception 'size: item too large (photo too big?)'; end if;
    if c='people' then
      isnew := not exists(select 1 from hx_members where household_id=s.hid and id=i);
      if not myadm then
        if isdel and coalesce(cur->>'addedBy','')<>s.mid then skipped:=skipped+1; continue; end if;
        if not isdel and not isnew and i<>s.mid and coalesce(cur->>'addedBy','')<>s.mid then skipped:=skipped+1; continue; end if;
        if isnew and not isdel then o := o || jsonb_build_object('addedBy',s.mid); end if;
      end if;
      if not isnew and cur is not null and cur ? 'addedBy' and not isdel then o := o || jsonb_build_object('addedBy',cur->>'addedBy'); end if;
      if isdel then
        if i=s.mid then skipped:=skipped+1; continue; end if;
        delete from hx_members where household_id=s.hid and id=i;
        delete from hx_sessions where household_id=s.hid and member_id=i;
      else
        pin := nullif(trim(coalesce(o->>'pin','')),'');
        o := o - 'pin' - 'id';
        if not isnew then
          update hx_members set name=coalesce(nullif(o->>'name',''),name),
            fam=case when myadm and i<>s.mid and (o ? 'fam') then coalesce((o->>'fam')::boolean,false) else fam end,
            adm=case when myadm and i<>s.mid and (o ? 'adm') then coalesce((o->>'adm')::boolean,false) else adm end,
            pin_hash=case when pin is not null then extensions.crypt(pin, extensions.gen_salt('bf')) else pin_hash end
          where household_id=s.hid and id=i;
        else
          insert into hx_members(household_id,id,name,fam,adm,pin_hash)
          values(s.hid,i,coalesce(nullif(o->>'name',''),'?'),
            case when myadm then coalesce((o->>'fam')::boolean,false) else false end,
            case when myadm then coalesce((o->>'adm')::boolean,false) else false end,
            extensions.crypt(coalesce(pin,'1234'), extensions.gen_salt('bf')));
        end if;
        o := o - 'fam' - 'adm';
      end if;
    end if;
    insert into hx_docs(household_id,col,id,data,deleted,updated_at,updated_by)
    values(s.hid,c,i,case when isdel then '{}'::jsonb else o - 'id' end,isdel,clock_timestamp(),s.mid)
    on conflict (household_id,col,id) do update set data=excluded.data, deleted=excluded.deleted, updated_at=excluded.updated_at, updated_by=excluded.updated_by;
    if c not in ('chat','prefs') and not (c='cfg' and i='main') then
      if isdel and cur is not null and c<>'people' then
        insert into hx_trash(household_id,col,id,data,by) values(s.hid,c,i,cur,s.mid)
          on conflict (household_id,col,id) do update set data=excluded.data, by=excluded.by, at=clock_timestamp();
      end if;
      if isdel and cur is null then null;
      else
        insert into hx_hist(household_id,col,id,act,by,why,prev)
        values(s.hid,c,i,case when isdel then 'del' when cur is null then 'add' else 'edit' end,s.mid,why,
          case when cur is not null and not isdel then cur - 'img' - 'pdf' - 'photo' - 'imgs' else null end);
      end if;
    end if;
    ok:=ok+1;
  end loop;
  return jsonb_build_object('ok',ok,'skipped',skipped);
end $function$;

-- 3) PIN lock per phone. A phone that has logged in before is never locked by someone else's wrong tries.
create table if not exists public.hx_login_dev(household_id uuid not null, member_id text not null, dev text not null,
  fails int not null default 0, lock_lvl int not null default 0, locked_until timestamptz, ok_at timestamptz,
  primary key(household_id, member_id, dev));
alter table public.hx_login_dev enable row level security;
revoke all on public.hx_login_dev from anon, authenticated;
alter table public.hx_login_fail add column if not exists member_id text;

drop function if exists public.hx_login(text,text,text);
create or replace function public.hx_login(p_code text, p_member text, p_pin text, p_dev text default null)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare h uuid; m hx_members; t text; dv text; dr hx_login_dev; trusted boolean; nf int; lv int;
begin
  select id into h from hx_households where code=upper(trim(p_code));
  if h is null then return jsonb_build_object('error','code'); end if;
  dv := left(coalesce(nullif(trim(p_dev),''),'-'),64);
  delete from hx_login_fail where at < now() - interval '1 day';
  select * into m from hx_members where household_id=h and id=p_member;
  if m.id is null then return jsonb_build_object('error','pin'); end if;
  select * into dr from hx_login_dev where household_id=h and member_id=p_member and dev=dv;
  trusted := dv<>'-' and dr.ok_at is not null;
  if dr.locked_until is not null and dr.locked_until > now() then return jsonb_build_object('error','lock'); end if;
  if not trusted then
    -- too many wrong tries on this home or this person from new phones: new phones wait, known phones keep working
    if (select count(*) from hx_login_fail where household_id=h and at > now() - interval '15 minutes') >= 30 then return jsonb_build_object('error','lock'); end if;
    if (select count(*) from hx_login_fail where household_id=h and member_id=p_member and at > now() - interval '1 hour') >= 15 then return jsonb_build_object('error','lock'); end if;
  end if;
  if m.pin_hash <> extensions.crypt(coalesce(p_pin,''), m.pin_hash) then
    insert into hx_login_fail(household_id, member_id) values(h, p_member);
    nf := coalesce(dr.fails,0) + 1; lv := coalesce(dr.lock_lvl,0);
    if nf >= 5 then
      lv := lv + 1; nf := 0;
      insert into hx_login_dev(household_id,member_id,dev,fails,lock_lvl,locked_until) values(h,p_member,dv,0,lv,
        now() + case when lv<=1 then interval '5 minutes' when lv=2 then interval '30 minutes' when lv=3 then interval '2 hours' else interval '12 hours' end)
      on conflict (household_id,member_id,dev) do update set fails=0, lock_lvl=excluded.lock_lvl, locked_until=excluded.locked_until;
    else
      insert into hx_login_dev(household_id,member_id,dev,fails) values(h,p_member,dv,nf)
      on conflict (household_id,member_id,dev) do update set fails=excluded.fails;
    end if;
    return jsonb_build_object('error','pin');
  end if;
  insert into hx_login_dev(household_id,member_id,dev,fails,lock_lvl,locked_until,ok_at) values(h,p_member,dv,0,0,null,now())
  on conflict (household_id,member_id,dev) do update set fails=0, lock_lvl=0, locked_until=null, ok_at=now();
  update hx_members set fails=0, lock_lvl=0, locked_until=null where household_id=h and id=p_member;
  t := encode(extensions.gen_random_bytes(24),'hex');
  delete from hx_sessions where household_id=h and member_id=p_member;
  delete from hx_push_subs where household_id=h and member_id=p_member;
  insert into hx_sessions(token,household_id,member_id) values(t,h,p_member);
  return jsonb_build_object('token',t,'member',p_member);
end $$;
grant execute on function public.hx_login(text,text,text,text) to anon, authenticated;

-- 5) photos in the name list only for a phone already logged in to this home
drop function if exists public.hx_members(text);
create or replace function public.hx_members(p_code text, p_token text default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare h uuid; ok boolean := false;
begin
  select id into h from hx_households where code=upper(trim(p_code));
  if h is null then raise exception 'home code invalid'; end if;
  if p_token is not null then ok := exists(select 1 from hx_sessions where token=p_token and household_id=h and last_seen > now() - interval '180 days'); end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'img',case when ok then coalesce(d.data->>'img','') else '' end) order by m.id)
    from hx_members m left join hx_docs d on d.household_id=h and d.col='people' and d.id=m.id and not d.deleted
    where m.household_id=h),'[]'::jsonb);
end $$;
grant execute on function public.hx_members(text,text) to anon, authenticated;

-- 6a) sign-up: at most 5 new homes an hour from one network, 300 an hour overall
create table if not exists public.hx_signup_ip(ip text not null, at timestamptz not null default now());
alter table public.hx_signup_ip enable row level security;
revoke all on public.hx_signup_ip from anon, authenticated;
create or replace function public.hx_signup(p_home text, p_name text, p_pin text, p_country text, p_phone text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare h uuid; c text; t text; tries int := 0; v_ip text;
begin
  p_home := left(trim(coalesce(p_home,'')),60); p_name := left(trim(coalesce(p_name,'')),40);
  if p_home='' or p_name='' then return jsonb_build_object('error','name'); end if;
  if coalesce(p_pin,'') !~ '^[0-9]{4}$' then return jsonb_build_object('error','pin'); end if;
  begin v_ip := left(trim(split_part(coalesce(current_setting('request.headers',true)::json->>'x-forwarded-for',''),',',1)),64); exception when others then v_ip := ''; end;
  delete from hx_signup_ip where at < now() - interval '1 day';
  if coalesce(v_ip,'')<>'' and (select count(*) from hx_signup_ip where hx_signup_ip.ip=v_ip and at > now()-interval '1 hour') >= 5 then
    return jsonb_build_object('error','busy'); end if;
  if (select count(*) from hx_households where created_at > now()-interval '1 hour') >= 300 then
    return jsonb_build_object('error','busy'); end if;
  loop
    c := (select string_agg(substr('ABCDEFGHJKMNPQRSTUVWXYZ23456789',1+floor(random()*31)::int,1),'') from generate_series(1,7));
    exit when not exists(select 1 from hx_households where code=c);
    tries := tries+1; if tries>10 then raise exception 'code gen failed'; end if;
  end loop;
  insert into hx_households(name,code,country,owner_phone) values(p_home,c,coalesce(nullif(upper(p_country),''),'IN'),nullif(trim(coalesce(p_phone,'')),''))
    returning id into h;
  if coalesce(v_ip,'')<>'' then insert into hx_signup_ip(ip) values(v_ip); end if;
  insert into hx_members(household_id,id,name,fam,adm,pin_hash) values(h,'p1',p_name,true,true,extensions.crypt(p_pin,extensions.gen_salt('bf')));
  insert into hx_docs(household_id,col,id,data,updated_by) values
    (h,'people','p1',jsonb_build_object('name',p_name,'phone',coalesce(p_phone,'')),'p1'),
    (h,'prefs','region',jsonb_build_object('v',coalesce(nullif(upper(p_country),''),'IN')),'p1');
  t := encode(extensions.gen_random_bytes(24),'hex');
  insert into hx_sessions(token,household_id,member_id) values(t,h,'p1');
  return jsonb_build_object('code',c,'token',t,'member','p1');
end $$;

-- 6b) push: at most 60 notifications per person in 10 minutes
create table if not exists public.hx_notify_log(household_id uuid not null, member_id text not null, at timestamptz not null default now());
alter table public.hx_notify_log enable row level security;
revoke all on public.hx_notify_log from anon, authenticated;
create or replace function public.hx_notify_targets(p_token text, p_for text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare h uuid; mm text; f boolean; nm text; hn text;
begin
  select hid,mid,fam into h,mm,f from hx_sess(p_token);
  delete from hx_notify_log where at < now() - interval '1 hour';
  if (select count(*) from hx_notify_log where household_id=h and member_id=mm and at > now() - interval '10 minutes') >= 60 then
    raise exception 'too many notifications, wait a few minutes'; end if;
  insert into hx_notify_log(household_id,member_id) values(h,mm);
  select coalesce(d.data->>'name',m.name) into nm from hx_members m
    left join hx_docs d on d.household_id=m.household_id and d.col='people' and d.id=m.id
    where m.household_id=h and m.id=mm;
  select name into hn from hx_households where id=h;
  return jsonb_build_object('from',nm,'home',hn,
    'pub',(select v from hx_secrets where k='vapid_public'),
    'priv',(select v from hx_secrets where k='vapid_private'),
    'subs',coalesce((select jsonb_agg(sub) from hx_push_subs p where p.household_id=h and p.member_id<>mm
       and (coalesce(p_for,'all')='all' or p.member_id=p_for)),'[]'::jsonb));
end $$;
revoke all on function public.hx_notify_targets(text,text) from public, anon, authenticated;

-- 4) legacy "plush" sign-up and owner tools: nobody outside can call them any more (the functions stay, can be re-granted)
revoke execute on function public.app_signup(text,text,text) from public, anon, authenticated;
revoke execute on function public.owner_delete_user(uuid) from public, anon, authenticated;
revoke execute on function public.owner_set_password(uuid,text) from public, anon, authenticated;
revoke execute on function public.owner_list_users() from public, anon, authenticated;
