// hx-yt: YouTube video search for the app's "🔍 ढूँढें" tab.
// Uses YouTube Data API v3 if secret YT_KEY is set, otherwise reads the public results page.
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, s = 200) =>
  new Response(JSON.stringify(o), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });
type V = { id: string; t: string; ch: string; len: string; views: string; ago: string };
const cache = new Map<string, { at: number; v: V[] }>();

const txt = (o: any): string => (o?.simpleText ?? (o?.runs || []).map((r: any) => r.text).join("") ?? "") || "";

async function viaApi(q: string, key: string, lang: string): Promise<V[]> {
  const u = new URL("https://www.googleapis.com/youtube/v3/search");
  Object.entries({ part: "snippet", type: "video", maxResults: "12", q, key, regionCode: "IN", relevanceLanguage: lang, safeSearch: "strict" })
    .forEach(([k, v]) => u.searchParams.set(k, v));
  const r = await fetch(u);
  if (!r.ok) throw new Error("api " + r.status);
  const j = await r.json();
  return (j.items || []).map((x: any) => ({ id: x.id.videoId, t: x.snippet.title, ch: x.snippet.channelTitle, len: "", views: "", ago: "" }));
}

async function viaPage(q: string, lang: string): Promise<V[]> {
  const r = await fetch("https://www.youtube.com/results?search_query=" + encodeURIComponent(q) + "&sp=EgIQAQ%253D%253D", {
    headers: {
      "Accept-Language": (lang === "en" ? "en-IN,en" : "hi-IN,hi") + ";q=0.9,en;q=0.8",
      "User-Agent": "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36",
      "Cookie": "CONSENT=YES+1; SOCS=CAI",
    },
  });
  const h = await r.text();
  const m = h.match(/var ytInitialData = (\{.*?\});<\/script>/s) || h.match(/ytInitialData"\]\s*=\s*(\{.*?\});/s);
  if (!m) throw new Error("page");
  const data = JSON.parse(m[1]);
  const out: V[] = [];
  const walk = (o: any) => {
    if (!o || typeof o !== "object" || out.length >= 12) return;
    if (o.videoRenderer?.videoId) {
      const v = o.videoRenderer;
      out.push({ id: v.videoId, t: txt(v.title), ch: txt(v.ownerText || v.longBylineText), len: txt(v.lengthText), views: txt(v.shortViewCountText), ago: txt(v.publishedTimeText) });
      return;
    }
    for (const k in o) walk(o[k]);
  };
  walk(data);
  return out;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const { token, q, lang } = await req.json();
    const query = String(q || "").trim().slice(0, 120);
    if (!query) return json({ items: [] });
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data, error } = await sb.rpc("hx_file_auth", { p_token: String(token || "") });
    if (error || !data?.ok) return json({ error: "session" }, 403);
    const ck = (lang || "") + "|" + query.toLowerCase();
    const c = cache.get(ck);
    if (c && Date.now() - c.at < 6 * 3600e3) return json({ items: c.v, cached: true });
    const key = Deno.env.get("YT_KEY");
    let items: V[] = [];
    let src = "page";
    try {
      if (key) { items = await viaApi(query, key, lang || "hi"); src = "api"; }
      else items = await viaPage(query, lang || "hi");
    } catch (e) {
      if (key) { items = await viaPage(query, lang || "hi"); src = "page"; } else throw e;
    }
    cache.set(ck, { at: Date.now(), v: items });
    return json({ items, src });
  } catch (e) {
    return json({ error: String((e as Error).message || e), items: [] }, 200);
  }
});
