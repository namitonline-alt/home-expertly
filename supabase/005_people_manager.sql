-- 2026-12-13: per-person "manage people" right (hx_members.adm).
-- Only members with adm can add/delete people, edit other people, or change fam/adm.
-- Everyone can still edit their own people doc (photo, phone, PIN).
-- Applied as migration home_expertly_people_manager via pg_get_functiondef + replace on hx_signup, hx_pull, hx_push.
alter table hx_members add column if not exists adm boolean not null default false;
update hx_members set adm=true where id='p1';
