// Supabase Edge Function "plan-import": liest einen Trainingsplan aus einem Foto oder PDF
// und gibt ihn als strukturierte Daten zurück (Name, WarmUp, Übungen, Gangplan, CoolDown).
// Secrets: ANTHROPIC_API_KEY (Pflicht), ANTHROPIC_MODEL (optional, Standard claude-sonnet-5-5)
// Verify JWT: AN lassen – nur angemeldete, freigeschaltete Mitglieder dürfen importieren.

const API = Deno.env.get("SUPABASE_URL") ?? "https://oshjdnvdfoaxbbnjhhvk.supabase.co";
const KEY = "sb_publishable_WVQM65WiYKX0ewiwba1WVA_Oxd-wJS9";
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, apikey, authorization, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json; charset=utf-8" } });

const PROMPT = `Du liest einen Krafttrainingsplan (Foto oder PDF, meist deutsch) und gibst ihn als JSON zurück.
Typischer Aufbau: Kopf mit Name des Plans, Trainer und Datum; Abschnitt "WarmUp"; Tabelle "Hauptteil" mit Nr. (1, 1.2, 2, 2.2 …),
Übung, Sätze, Wdh., Pause, optional % Max-Kraft (als Bereich wie "60-70%" oder pro Satz in Spalten "Wdh. 1 … Wdh. 5"
oder als "80/85/95/80"), Bemerkung; optional "CoolDown – Gangplan" (z. B. "3 Runden: 40 s Übung / 20 s Pause – 2 min Pause
nach jeder Runde") mit Stationen; Abschnitt "CoolDown".
Antworte NUR mit einem JSON-Objekt in genau dieser Form, ohne Erklärungen:
{"name":"…","plan_date":"YYYY-MM-DD oder null","for_whom":"Person/Gruppe oder null",
 "warmup":["Zeile", …],
 "items":[{"name":"Übungsname","sub":false,"sets":3,"reps":"10-12","rest":"1 min","pct":"","note":""}],
 "circuit":{"on":false,"rounds":3,"work":40,"rest":20,"pause":120,"items":[{"name":"…","note":""}]},
 "cooldown":["Zeile", …]}
Regeln: "sub" ist true für Unterübungen wie 1.2, 2.2. "sets" ist eine Zahl (bei "3 + WarmUp" → 3). "reps" und "rest" als Text wie im Plan.
"pct": Prozent pro Satz mit "/" getrennt (z. B. "80/85/90/95/85"), ein Bereich als "60-70", eine Zahl als "75", sonst "". Keine %-Zeichen.
Hinweise wie "pro Seite", "Erklärung im Bild", Geräte (z. B. "Kurzhantel, Bank in Sitzposition") gehören in "note".
Wenn eine Übung einer dieser bekannten Übungen entspricht, verwende genau diesen Namen: {{KNOWN}}.
Unleserliches weglassen, nichts erfinden.`;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return json({ error: "Nicht erlaubt" }, 405);
  const key = Deno.env.get("ANTHROPIC_API_KEY");
  if (!key) return json({ error: "ANTHROPIC_API_KEY fehlt in den Secrets der Edge Function." }, 500);

  // Nur freigeschaltete Mitglieder
  const auth = req.headers.get("authorization") ?? "";
  const ok = await fetch(`${API}/rest/v1/rpc/me_active`, {
    method: "POST", headers: { apikey: KEY, authorization: auth, "Content-Type": "application/json" }, body: "{}",
  }).then((r) => r.ok ? r.json() : false).catch(() => false);
  if (ok !== true) return json({ error: "Keine Berechtigung." }, 403);

  let p: { type?: string; data?: string; known?: string[] };
  try { p = await req.json(); } catch { return json({ error: "Ungültige Anfrage." }, 400); }
  const type = String(p.type ?? "");
  const data = String(p.data ?? "");
  if (!data || data.length > 14_000_000) return json({ error: "Datei fehlt oder ist zu groß (max. ca. 10 MB)." }, 400);
  const known = (Array.isArray(p.known) ? p.known : []).slice(0, 300).map((x) => String(x).slice(0, 80));

  const block = type === "application/pdf"
    ? { type: "document", source: { type: "base64", media_type: "application/pdf", data } }
    : { type: "image", source: { type: "base64", media_type: ["image/jpeg", "image/png", "image/webp", "image/gif"].includes(type) ? type : "image/jpeg", data } };

  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({
      model: Deno.env.get("ANTHROPIC_MODEL") || "claude-sonnet-5-5",
      max_tokens: 4000,
      messages: [{ role: "user", content: [block, { type: "text", text: PROMPT.replace("{{KNOWN}}", known.join(" | ") || "(keine)") }] }],
    }),
  });
  const out = await r.json().catch(() => ({}));
  if (!r.ok) return json({ error: "Texterkennung fehlgeschlagen: " + String(out?.error?.message ?? r.status).slice(0, 200) }, 502);
  const text = (out.content ?? []).filter((c: { type: string }) => c.type === "text").map((c: { text: string }) => c.text).join("");
  const m = text.match(/\{[\s\S]*\}/);
  if (!m) return json({ error: "Im Bild wurde kein Plan erkannt." }, 422);
  try { return json({ plan: JSON.parse(m[0]) }); } catch { return json({ error: "Der erkannte Plan war unvollständig. Bitte ein schärferes Foto versuchen." }, 422); }
});
