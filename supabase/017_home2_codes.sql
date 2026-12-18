-- 017: Home 2 needs a one-time code given by the company (namit 18 Dec 2026).
create table if not exists public.hx_h2codes(
  code text primary key,
  made_at timestamptz not null default now(),
  used_at timestamptz,
  used_by_home uuid,
  used_by_member text
);
alter table public.hx_h2codes enable row level security;
revoke all on public.hx_h2codes from public, anon, authenticated;

create or replace function public.hx_h2code_use(p_token text, p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare h uuid; mm text; f boolean; c text := upper(regexp_replace(coalesce(p_code,''),'\s','','g'));
begin
  select hid,mid,fam into h,mm,f from hx_sess(p_token);
  if h is null then return jsonb_build_object('ok',false,'error','session'); end if;
  if c !~ '^H2-' then c := 'H2-'||c; end if;
  update hx_h2codes set used_at=now(), used_by_home=h, used_by_member=mm
   where code=c and used_at is null;
  if found then return jsonb_build_object('ok',true); end if;
  return jsonb_build_object('ok',false,'error','bad');
end $$;
revoke all on function public.hx_h2code_use(text,text) from public;
grant execute on function public.hx_h2code_use(text,text) to anon, authenticated;

insert into public.hx_h2codes(code) values
 ('H2-NMK8FQ'),('H2-GH5E5H'),('H2-8MENNZ'),('H2-47H29Y'),('H2-QB4KRG'),
 ('H2-NDGQB9'),('H2-5V26J4'),('H2-G6V3R4'),('H2-HHR7NZ'),('H2-DKMHXX')
on conflict do nothing;
