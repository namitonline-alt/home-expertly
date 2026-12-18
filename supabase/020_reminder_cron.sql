-- 020 (namit 18 Dec): every minute, hx-remind sends due calendar / office reminders as push.
create extension if not exists pg_net;
insert into hx_secrets(k,v) values('cron_key', encode(extensions.gen_random_bytes(24),'hex')) on conflict (k) do nothing;
select cron.unschedule('hx-remind') where exists (select 1 from cron.job where jobname='hx-remind');
select cron.schedule('hx-remind','* * * * *', $$select net.http_post(url:='https://sawiwcleqyczvjyadqbu.supabase.co/functions/v1/hx-remind', headers:=jsonb_build_object('Content-Type','application/json','x-cron-key',(select v from public.hx_secrets where k='cron_key')), body:='{}'::jsonb)$$);
