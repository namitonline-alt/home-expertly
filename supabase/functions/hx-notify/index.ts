// hx-notify: sends a Web Push notification to the other members of a home
// for chat, personal messages, new jobs, shopping-list items and announcements. Called by the app with its session token.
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
    const { token, kind, text, for: to } = await req.json();
    if (!token || !text) return json({ error: "missing" }, 400);
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data, error } = await sb.rpc("hx_notify_targets", { p_token: token, p_for: to || "all" });
    if (error) return json({ error: error.message }, 403);
    webpush.setVapidDetails("https://myhomezy.vercel.app", data.pub, data.priv);
    const META: Record<string, [string, string, string]> = { chat: ["💬 ", "/#chat", "hx-chat"], msg: ["✉️ ", "/#msgs", "hx-msg"], task: ["📋 ", "/#tasks", "hx-task"], ann: ["📢 ", "/#home", "hx-ann"], list: ["🛒 ", "/#list", "hx-list"], menu: ["🍽️ ", "/#tasks", "hx-menu"], rem: ["⏰ ", "/#cal", "hx-rem"] };
    const m = META[kind] || META.chat;
    const payload = JSON.stringify({ title: m[0] + (data.from || "Homezy"), body: String(text).slice(0, 180), url: m[1], tag: m[2] });
    let sent = 0, dropped = 0;
    await Promise.all((data.subs || []).map(async (s: any) => {
      try { await webpush.sendNotification(s, payload, { TTL: 3600, urgency: "high" }); sent++; }
      catch (e: any) {
        if (e && (e.statusCode === 404 || e.statusCode === 410)) { await sb.rpc("hx_sub_drop", { p_endpoint: s.endpoint }); dropped++; }
        else console.log("push fail", e && e.statusCode, e && e.body);
      }
    }));
    return json({ ok: true, sent, dropped });
  } catch (e) {
    return json({ error: String(e) }, 500);
  }
});
