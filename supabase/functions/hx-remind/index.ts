// hx-remind: runs every minute (pg_cron + pg_net). Sends the push for calendar reminders (notes kind "rem")
// and Home 2 office reminders (cfg kind "orem") whose date + time has come, once per day.
// At 7:30 in the morning, on a person's own page only: one Calendar message, only for what is on that very date.
// Also, once a day each: medicines not taken yet (four fixed times) and vehicle dates two days ahead (9 in the morning).
// Home 1 reminders go only to the people they are for (or everyone in that home when "all").
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";
import { MEDT, calDue, medDue, vehDue, type Msg } from "./due.ts";

const json = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
const waLink = (ph: string, msg: string) => { let d = String(ph || "").replace(/\D/g, ""); if (d.length === 10) d = "91" + d; return "https://wa.me/" + d + "?text=" + encodeURIComponent(msg || ""); };

Deno.serve(async (req) => {
  try {
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data: sec } = await sb.from("hx_secrets").select("k,v").in("k", ["cron_key", "vapid_public", "vapid_private"]);
    const S: Record<string, string> = {}; (sec || []).forEach((r: any) => S[r.k] = r.v);
    if (!S.cron_key || req.headers.get("x-cron-key") !== S.cron_key) return json({ error: "no" }, 403);
    webpush.setVapidDetails("https://myhomezy.vercel.app", S.vapid_public, S.vapid_private);
    const ist = new Date(Date.now() + 5.5 * 3600e3), today = ist.toISOString().slice(0, 10), now = ist.toISOString().slice(11, 16);
    const back = new Date(ist.getTime() - 30 * 60e3).toISOString().slice(11, 16);
    const inWin = (t: string) => t <= now && (back > now ? true : t >= back);
    const { data: docs } = await sb.from("hx_docs").select("household_id,col,id,data").eq("deleted", false).in("col", ["notes", "cfg"]).in("data->>kind", ["rem", "orem"]).neq("data->>time", "");
    let sent = 0;
    for (const d of docs || []) {
      const x: any = d.data || {}; if (!x.time || x.sent === today || (x.kind === "rem" && x.dn === today)) continue;
      const last = new Date(Date.UTC(+today.slice(0, 4), +today.slice(5, 7), 0)).getUTCDate();
      const dayOk = x.date === today || (x.kind === "rem" && x.mon && String(x.date || "") <= today && Math.min(+String(x.date).slice(8), last) === +today.slice(8)) || (x.kind === "rem" && x.yearly && String(x.date || "").slice(5) === today.slice(5));
      if (!dayOk || !inWin(String(x.time))) continue;
      if (x.kind === "orem" && x.done) continue;
      let q = sb.from("hx_push_subs").select("sub").eq("household_id", d.household_id);
      const to = x.kind === "orem" ? (x.by || "") : (x.for && x.for !== "all" ? x.for : "");
      if (to) q = q.in("member_id", String(to).split(","));
      const { data: subs } = await q;
      const body = "⏰ " + String(x.text || "").slice(0, 150) + (x.kind === "orem" && x.who ? " · " + x.who : "");
      const url = x.kind === "orem" ? (x.ph ? waLink(x.ph, (x.msg || x.text || "") + (x.nofoot ? "" : "\n\n— ⏰ Reminder sent via HomeZy 🏡 · myhomezy.vercel.app")) : "/#orem") : "/#cal";
      const payload = JSON.stringify({ title: x.kind === "orem" && x.ph ? "⏰ Homezy · 📲 WhatsApp" : "⏰ Homezy", body, url, tag: (x.kind === "orem" ? "hx-or-" : "hx-rem-") + d.id });
      let n = 0;
      await Promise.all((subs || []).map(async (s: any) => {
        try { await webpush.sendNotification(s.sub, payload, { TTL: 3600, urgency: "high" }); sent++; n++; }
        catch (e: any) { if (e && (e.statusCode === 404 || e.statusCode === 410)) await sb.rpc("hx_sub_drop", { p_endpoint: s.sub && s.sub.endpoint }); }
      }));
      await sb.from("hx_docs").update({ data: { ...x, sent: today, sentAt: now, sentN: n }, updated_at: new Date().toISOString() }).eq("household_id", d.household_id).eq("col", d.col).eq("id", d.id);
    }
    // one run only: the row in hx_secrets is written first, so a second run on the same day finds it and stops
    const claim = async (k: string) => { const { error } = await sb.from("hx_secrets").insert({ k: "run_" + k, v: today }); if (!error) return true; const { data } = await sb.from("hx_secrets").update({ v: today }).eq("k", "run_" + k).neq("v", today).select("k"); return !!(data && data.length); };
    const all = async (col: string, like = "") => { const out: any[] = []; for (let i = 0; ; i += 1000) { let q = sb.from("hx_docs").select("household_id,id,data").eq("deleted", false).eq("col", col).order("household_id").order("id").range(i, i + 999); if (like) q = q.like("id", like); const { data, error } = await q; if (error) throw error; out.push(...(data || [])); if (!data || data.length < 1000) return out; } };
    const win = (t: string) => t <= now && (back > now || t >= back), msgs: Msg[] = [];
    for (const z of Object.keys(MEDT)) if (win(MEDT[z]) && await claim("med_" + z)) msgs.push(...medDue(await all("meds"), await all("prefs", "mnoti_%"), z, today));
    if (win("09:00") && await claim("veh")) msgs.push(...vehDue(await all("vehicles"), today));
    if (win("07:30") && await claim("cal")) {
      const own: { hid: string; to: string }[] = [], D: Record<string, any[]> = {};
      for (let i = 0; ; i += 1000) { const { data, error } = await sb.from("hx_households").select("id,hx_members(id)").not("personal_of", "is", null).order("id").range(i, i + 999); if (error) throw error; for (const h of (data || []) as any[]) for (const p of h.hx_members || []) own.push({ hid: h.id, to: p.id }); if (!data || data.length < 1000) break; }
      for (const c of ["notes", "bills", "cfg", "hcare", "vehicles"]) D[c] = await all(c);
      msgs.push(...calDue(own, D, today));
    }
    for (const m of msgs) {
      const { data: subs } = await sb.from("hx_push_subs").select("sub").eq("household_id", m.hid).eq("member_id", m.to);
      const payload = JSON.stringify({ title: "HomeZy", body: m.body, url: m.url, tag: m.tag });
      await Promise.all((subs || []).map(async (s: any) => {
        try { await webpush.sendNotification(s.sub, payload, { TTL: 3600, urgency: "high" }); sent++; }
        catch (e: any) { if (e && (e.statusCode === 404 || e.statusCode === 410)) await sb.rpc("hx_sub_drop", { p_endpoint: s.sub && s.sub.endpoint }); }
      }));
    }
    return json({ ok: true, sent });
  } catch (e) { return json({ error: String(e) }, 500); }
});
