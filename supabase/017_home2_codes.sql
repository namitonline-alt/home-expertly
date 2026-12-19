-- 017: Home 2 needs a one-time code given by the company.
-- NOTE: the real one-time codes are NOT kept in this file. They live only
-- in the hx_h2codes table in the database. (The earlier draft of this file
-- listed sample codes; those have all been disabled.)
create table if not exists public.hx_h2codes(
  code text primary key,
  made_at timestamptz not null default now(),
  used_at timestamptz,
  used_by_home uuid,
  used_by_member text
);
