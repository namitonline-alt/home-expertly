# Techno X (home app, was Home Expertly)
Household app (PWA) for the whole family and home team: lists by voice, medicines, bills (family only), team accounts (family only), gate log, SOS with location, chat, recipes. Hindi + English.

- Static files: `index.html`, `sw.js`, `manifest.json`, icons. No build step.
- Data: Supabase project "Techno X" (`hx_*` tables). All access goes through SECURITY DEFINER RPCs (`hx_members`, `hx_login`, `hx_pull`, `hx_push`, `hx_logout`); see `supabase/001_home_expertly.sql`.
- Family-only collections (`bills`, `spend`, `team`, `cfg`) are filtered on the server.
- Open with `/?h=<home code>`; first PIN is 1234 (change it in settings).
