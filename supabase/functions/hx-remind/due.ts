// What is due today: medicines not taken yet, and vehicle dates two days ahead. Pure functions, no database.
// Times are Indian time. The message never names the medicine, because it can show on a locked phone.
export const MEDT: Record<string, string> = { m: "08:30", a: "13:00", e: "17:00", n: "20:30" };
const WHEN: Record<string, string> = { m: "morning", a: "afternoon", e: "evening", n: "night" };
export type Msg = { hid: string; to: string; body: string; url: string; tag: string };

export function medDue(meds: any[], prefs: any[], slot: string, today: string): Msg[] {
  const off = new Set(prefs.filter((p) => String(p.id).startsWith("mnoti_") && p.data && p.data.v === false).map((p) => p.household_id + "|" + String(p.id).slice(6)));
  const by = new Map<string, number>();
  for (const d of meds) {
    const m = d.data || {};
    if (!m.who || m.stop || m.nr || (m.day && m.day !== today)) continue;
    if (!Array.isArray(m.slots) || !m.slots.includes(slot)) continue;
    const t = (m.taken || {})[today];
    if (Array.isArray(t) && t.includes(slot)) continue;
    const k = d.household_id + "|" + m.who;
    if (!off.has(k)) by.set(k, (by.get(k) || 0) + 1);
  }
  return [...by].map(([k, n]) => { const i = k.indexOf("|"); return { hid: k.slice(0, i), to: k.slice(i + 1), body: "💊 Time for your " + WHEN[slot] + " medicine" + (n > 1 ? "s" : "") + ". Tap Taken after you take it.", url: "/#meds", tag: "hx-med-" + slot }; });
}

const emiNext = (v: any, today: string) => {
  if (!(v.emiOn !== undefined ? v.emiOn : v.emiAmt)) return "";
  const dd = String(Math.min(Number(v.emiDay) || 5, 28)).padStart(2, "0"), here = today.slice(0, 8) + dd;
  if (here >= today) return here;
  const y = Number(today.slice(0, 4)), m = Number(today.slice(5, 7));
  return (m === 12 ? y + 1 : y) + "-" + String(m === 12 ? 1 : m + 1).padStart(2, "0") + "-" + dd;
};
export function vehDue(vehicles: any[], today: string): Msg[] {
  const on = new Date(Date.parse(today + "T00:00:00Z") + 2 * 864e5).toISOString().slice(0, 10), out: Msg[] = [];
  for (const d of vehicles) {
    const v = d.data || {}; if (v.arch) continue;
    const L: string[] = [];
    if (v.puc === on) L.push("Pollution (PUC)"); if (v.ins === on) L.push("Insurance"); if (v.svc === on) L.push("Service");
    if (emiNext(v, today) === on) L.push("EMI");
    for (const r of Array.isArray(v.rems) ? v.rems : []) if (r && r.d === on && r.n) L.push(String(r.n).slice(0, 40));
    if (!L.length) continue;
    for (const to of new Set([v.by, v.driver].filter(Boolean))) out.push({ hid: d.household_id, to: String(to), body: "🚗 " + String(v.name || "Vehicle").slice(0, 40) + ": " + L.join(", ") + " in 2 days", url: "/#veh", tag: "hx-veh-" + d.id });
  }
  return out;
}
