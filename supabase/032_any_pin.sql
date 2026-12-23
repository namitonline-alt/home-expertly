-- 032 (23 Dec 2026): Rimcy's decision: a person may choose any 4-number PIN (their choice). 5 wrong tries still lock for 15 minutes. Applied to Techno X.
create or replace function hx_acc_pin_ok(p_pin text) returns boolean language sql immutable as $$
  select coalesce(p_pin,'') ~ '^\d{4}$' $$;
