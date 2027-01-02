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

// Calendar of a person's own page (never a group): one message at 7:30 in the morning with everything of today (with its time). Two days ahead only for a thing where the person ticked it (b2).
// No amounts and no names of people or doctors, because it can show on a locked phone.
// A thing with a time is in the morning message and also rings at its own time.
// Left out because they already send by themselves: the doctor's note (hv), vehicles 2 days before.
export function calDue(own: { hid: string; to: string }[], D: Record<string, any[]>, today: string): Msg[] {
  const in2 = new Date(Date.parse(today + "T00:00:00Z") + 2 * 864e5).toISOString().slice(0, 10), out: Msg[] = [];
  const last = (d: string) => new Date(Date.UTC(+d.slice(0, 4), +d.slice(5, 7), 0)).getUTCDate();
  const by: Record<string, Map<string, any[]>> = {};
  for (const c of Object.keys(D)) { const m = new Map<string, any[]>(); for (const r of D[c]) { const l = m.get(r.household_id); if (l) l.push(r); else m.set(r.household_id, [r]); } by[c] = m; }
  for (const { hid, to } of own) {
    const g = (c: string) => ((by[c] && by[c].get(hid)) || []).map((r) => ({ ...(r.data || {}), id: r.id }));
    const notes = g("notes"), rems = notes.filter((n) => n.kind === "rem" && !n.hv && !String(n.id).startsWith("hv_")), cfg = g("cfg");
    const nm = (r: any): string => (r.cat === "doc" ? ({ dr: "Doctor", mt: "Meeting", wk: "Work visit", vs: "Visit" } as any)[r.ak] || "Appointment" : r.cat === "money" ? "Money to return" : String(r.text || "").slice(0, 40));
    const list = (day: string) => {
      const L: string[] = [], now = day === today, on = (x: any) => x.date === day || (x.yearly && String(x.date || "").slice(5) === day.slice(5) && x.date <= day);
      const at = (t: any) => { const [h, m] = String(t || "").split(":").map(Number); return now && t && h >= 0 ? " " + (h % 12 || 12) + ":" + String(m || 0).padStart(2, "0") + (h < 12 ? " AM" : " PM") : ""; };
      for (const r of rems) if (on(r) && r.dn !== day && !(r.ref && cfg.some((c) => c.id === r.ref && (c.due || c.date) === r.date))) L.push(nm(r) + at(r.time));
      for (const b of g("bills")) if (+b.day && Math.min(+b.day, last(day)) === +day.slice(8) && !(b.paid || []).includes(day.slice(0, 7))) L.push(String(b.name || "Bill").slice(0, 40));
      for (const x of cfg) { if (x.kind === "lend" && !x.back && x.due === day) L.push(x.type === "took" ? "Money to return" : "Money to get back"); if (x.kind === "shagun" && x.g && x.date === day) L.push(String(x.g).slice(0, 40)); }
      for (const n of notes) if (n.kind === "day" && n.date && String(n.date).slice(5) === day.slice(5)) L.push(n.type === "a" ? "Anniversary" : n.type === "o" ? "Special day" : "Birthday");
      if (now) for (const h of g("hcare")) if (h.kind === "doc" && h.nv === day && h.nvd !== day) L.push("Doctor" + at(h.nvt));
      if (now) for (const v of g("vehicles")) { if (v.arch) continue; const n = String(v.name || "Vehicle").slice(0, 30); if (v.puc === day) L.push(n + " PUC"); if (v.ins === day) L.push(n + " insurance"); if (v.svc === day) L.push(n + " service"); if (emiNext(v, day) === day && String(v.emiLast || "") < day.slice(0, 7)) L.push(n + " EMI"); for (const r of Array.isArray(v.rems) ? v.rems : []) if (r && r.d === day && r.n) L.push(n + ": " + String(r.n).slice(0, 30)); }
      const U = [...new Set(L.filter(Boolean))];
      return U.length > 8 ? U.slice(0, 8).join(", ") + " and " + (U.length - 8) + " more" : U.join(", ");
    };
    const a = list(today), b = [...new Set(rems.filter((r) => r.b2 && r.dn !== in2 && (r.date === in2 || (r.yearly && String(r.date || "").slice(5) === in2.slice(5) && r.date <= in2))).map(nm))].join(", ");
    if (a || b) out.push({ hid, to, body: "📅 " + [a && "Today: " + a, b && "In 2 days: " + b].filter(Boolean).join(". "), url: "/#cal", tag: "hx-cal" });
  }
  return out;
}
