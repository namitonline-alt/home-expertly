// hx-fetch: download a lab-report PDF/photo from a link the user pasted, so it can be saved in Reports.
// Session-checked (hx_file_auth). Only public https/http hosts, no private/local addresses, max 20 MB,
// only PDF or image responses. Nothing is stored here: the bytes go back to the phone, which uploads them via hx-file.
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Expose-Headers": "x-hx-name, content-type",
};
const json = (o: unknown, s = 200) =>
  new Response(JSON.stringify(o), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });
const MAX = 20 * 1024 * 1024;

function privateHost(h: string): boolean {
  h = h.toLowerCase().replace(/^\[|\]$/g, "");
  if (h === "localhost" || h.endsWith(".localhost") || h.endsWith(".local") || h.endsWith(".internal")) return true;
  if (/^\d+\.\d+\.\d+\.\d+$/.test(h)) {
    const [a, b] = h.split(".").map(Number);
    return a === 10 || a === 127 || a === 0 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) || (a === 100 && b >= 64 && b <= 127) || a >= 224;
  }
  if (h.includes(":")) return h === "::1" || h.startsWith("fc") || h.startsWith("fd") || h.startsWith("fe80") || h.startsWith("::ffff:");
  return false;
}
async function resolvesPrivate(h: string): Promise<boolean> {
  if (/^\d+\.\d+\.\d+\.\d+$/.test(h) || h.includes(":")) return privateHost(h);
  try {
    const ips = [...(await Deno.resolveDns(h, "A").catch(() => [])), ...(await Deno.resolveDns(h, "AAAA").catch(() => []))];
    return ips.some((ip) => privateHost(ip));
  } catch { return false; }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const { token, url } = await req.json();
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data, error } = await sb.rpc("hx_file_auth", { p_token: String(token || "") });
    if (error || !data?.ok) return json({ error: "session" }, 403);
    let u = new URL(String(url || ""));
    for (let hop = 0; hop < 5; hop++) {
      if (!/^https?:$/.test(u.protocol) || privateHost(u.hostname) || await resolvesPrivate(u.hostname)) return json({ error: "blocked" }, 400);
      const r = await fetch(u, {
        redirect: "manual",
        headers: { "User-Agent": "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36", "Accept": "application/pdf,image/*,*/*;q=0.5" },
      });
      if (r.status >= 300 && r.status < 400 && r.headers.get("location")) { u = new URL(r.headers.get("location")!, u); continue; }
      if (!r.ok) return json({ error: "http " + r.status }, 400);
      const ct = (r.headers.get("content-type") || "").toLowerCase();
      const len = Number(r.headers.get("content-length") || 0);
      if (len > MAX) return json({ error: "too big" }, 400);
      const buf = new Uint8Array(await r.arrayBuffer());
      if (buf.length > MAX) return json({ error: "too big" }, 400);
      const isPdf = ct.includes("pdf") || (buf[0] === 0x25 && buf[1] === 0x50 && buf[2] === 0x44 && buf[3] === 0x46);
      const isImg = /^image\/(jpeg|png|webp|gif|heic|heif)/.test(ct);
      if (!isPdf && !isImg) return json({ error: "not a file", page: ct.includes("html") }, 400);
      const cd = r.headers.get("content-disposition") || "";
      const nm = (cd.match(/filename\*?=(?:UTF-8'')?"?([^";]+)/i)?.[1]) || decodeURIComponent(u.pathname.split("/").pop() || "") || "report";
      const name = /\.(pdf|jpe?g|png|webp|gif|heic)$/i.test(nm) ? nm : nm + (isPdf ? ".pdf" : ".jpg");
      return new Response(buf, { headers: { ...CORS, "Content-Type": isPdf ? "application/pdf" : ct, "x-hx-name": encodeURIComponent(name.slice(0, 120)) } });
    }
    return json({ error: "too many redirects" }, 400);
  } catch (e) {
    return json({ error: String((e as Error).message || e) }, 400);
  }
});
