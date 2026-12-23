// hx-joinpush: tells the heads of a Home that someone asked to join. Called by the asking phone with its account token and the Home link key.
// The database decides who gets it (only that Home's heads) and allows one push per request.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, s = 200) =>
  new Response(JSON.stringify(o), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const { acc, key } = await req.json();
    if (!acc || !key) return json({ error: "missing" }, 400);
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data, error } = await sb.rpc("hx_join_push_targets", { p_acc: String(acc), p_key: String(key) });
    if (error) return json({ error: "no" }, 403);
    const subs = (data && data.subs) || [];
    if (!subs.length) return json({ ok: true, sent: 0 });
    webpush.setVapidDetails("https://myhomezy.vercel.app", data.pub, data.priv);
    const payload = JSON.stringify({ title: "🔔 " + (data.home || "HomeZy"), body: String(data.from || "Someone").slice(0, 60) + " wants to join. Open HomeZy to allow.", url: "/#home", tag: "hx-join" });
    let sent = 0;
    await Promise.all(subs.map(async (s: any) => {
      try { await webpush.sendNotification(s, payload, { TTL: 3600, urgency: "high" }); sent++; }
      catch (e: any) {
        if (e && (e.statusCode === 404 || e.statusCode === 410)) await sb.rpc("hx_sub_drop", { p_endpoint: s.endpoint });
      }
    }));
    return json({ ok: true, sent });
  } catch (_e) {
    return json({ error: "bad" }, 500);
  }
});
