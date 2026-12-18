-- 021 (namit 18 Dec, week 1): weekly backup of all home data (last 4 weeks kept) + in-app feedback.
create table if not exists hx_backup(snap date not null, household_id uuid not null, col text not null, id text not null,
  data jsonb, deleted boolean, updated_at timestamptz, primary key(snap, household_id, col, id));
alter table hx_backup enable row level security;
create or replace function public.hx_weekly_backup() returns void language plpgsql security definer set search_path to 'public' as $$
begin
  insert into hx_backup(snap,household_id,col,id,data,deleted,updated_at)
    select current_date, household_id, col, id, data, deleted, updated_at from hx_docs
    on conflict do nothing;
  delete from hx_backup where snap < current_date - 28;
end $$;
select cron.unschedule('hx-backup') where exists (select 1 from cron.job where jobname='hx-backup');
-- Sunday 21:30 UTC = Monday 3:00 AM IST
select cron.schedule('hx-backup','30 21 * * 0', $$select public.hx_weekly_backup()$$);
select public.hx_weekly_backup();

create table if not exists hx_feedback(id bigserial primary key, household_id uuid not null, member_id text not null,
  kind text not null default 'idea', text text not null, at timestamptz not null default now(), done boolean not null default false);
alter table hx_feedback enable row level security;
create or replace function public.hx_feedback_add(p_token text, p_kind text, p_text text) returns jsonb
 language plpgsql security definer set search_path to 'public' as $$
declare s record;
begin
  select * into s from hx_sess(p_token);
  if coalesce(trim(p_text),'')='' then return jsonb_build_object('error','empty'); end if;
  if (select count(*) from hx_feedback where household_id=s.hid and member_id=s.mid and at > now() - interval '1 hour') >= 10 then
    return jsonb_build_object('error','many'); end if;
  insert into hx_feedback(household_id,member_id,kind,text) values(s.hid,s.mid,left(coalesce(p_kind,'idea'),10),left(p_text,2000));
  return jsonb_build_object('ok',true);
end $$;
grant execute on function public.hx_feedback_add(text,text,text) to anon, authenticated;
