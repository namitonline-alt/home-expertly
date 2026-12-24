// hx-file: upload / open report & prescription files (PDF or photo) in the private
// "hx-files" bucket. The app sends its session token; access follows report visibility.
// ?k=trip uploads a trip file (max 5 MB); who may open it is decided by hx_file_ok (047).
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-hx-token, x-hx-name",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, s = 200) =>
  new Response(JSON.stringify(o), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });
const OK_TYPES = ["application/pdf", "image/jpeg", "image/png", "image/webp", "image/heic", "image/heif"];

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const url = new URL(req.url);
    if (url.searchParams.get("a") === "get") {
      const { token, path } = await req.json();
      const { data, error } = await sb.rpc("hx_file_auth", { p_token: token, p_path: path });
      if (error || !data?.ok) return json({ error: "denied" }, 403);
      const { data: s, error: e2 } = await sb.storage.from("hx-files").createSignedUrl(path, 600);
      if (e2) return json({ error: e2.message }, 404);
      return json({ url: s.signedUrl });
    }
    // upload: raw file body, token + name in headers
    const token = req.headers.get("x-hx-token") || "";
    const type = (req.headers.get("content-type") || "").split(";")[0];
    if (!OK_TYPES.includes(type)) return json({ error: "type" }, 400);
    const { data, error } = await sb.rpc("hx_file_auth", { p_token: token });
    if (error || !data?.ok) return json({ error: "session" }, 403);
    const body = new Uint8Array(await req.arrayBuffer());
    // trip files (tickets, bookings, outfit pictures): own area, the uploader's member id is part of the path (set here, never by the phone)
    const trip = url.searchParams.get("k") === "trip";
    if (trip && !/^[\w-]{1,40}$/.test(String(data.mid || ""))) return json({ error: "member" }, 400);
    if (body.length > (trip ? 5 : 20) * 1024 * 1024) return json({ error: "size" }, 413);
    const raw = decodeURIComponent(req.headers.get("x-hx-name") || "file");
    const safe = raw.replace(/[^\w.\-]+/g, "_").slice(-60) || "file";
    const path = trip ? `${data.hid}/trip/${data.mid}/${crypto.randomUUID()}-${safe}` : `${data.hid}/${crypto.randomUUID()}-${safe}`;
    const { error: e3 } = await sb.storage.from("hx-files").upload(path, body, { contentType: type, upsert: false });
    if (e3) return json({ error: e3.message }, 500);
    return json({ path, size: body.length });
  } catch (e) {
    return json({ error: String(e) }, 500);
  }
});
