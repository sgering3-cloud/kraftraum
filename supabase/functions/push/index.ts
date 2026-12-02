// Supabase Edge Function "push": verschickt Push-Benachrichtigungen des Kraftraums.
//  GET  → liefert den öffentlichen Schlüssel (oder beim ersten Mal neue Schlüssel zum Eintragen)
//  POST → Versand (nur von der Datenbank, mit Header x-hook-secret)
// Secrets: HOOK_SECRET (frei gewähltes Geheimwort, gleich wie in push.sql), VAPID_PUBLIC, VAPID_PRIVATE
// Verify JWT: AUS
import webpush from "npm:web-push@3.6.7";

const SITE = "https://kraftraum.s-gering3.workers.dev/";
const API = Deno.env.get("SUPABASE_URL") ?? "https://oshjdnvdfoaxbbnjhhvk.supabase.co";
const KEY = "sb_publishable_WVQM65WiYKX0ewiwba1WVA_Oxd-wJS9"; // öffentlicher Schlüssel (wie auf der Website)
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, apikey, authorization, x-client-info",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o, null, 2), { status, headers: { ...cors, "Content-Type": "application/json; charset=utf-8" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  const pub = Deno.env.get("VAPID_PUBLIC") ?? "";
  const priv = Deno.env.get("VAPID_PRIVATE") ?? "";

  if (req.method === "GET") {
    if (pub && priv) return json({ publicKey: pub });
    const k = webpush.generateVAPIDKeys();
    return json({
      hinweis: "Push ist noch nicht eingerichtet. Trage diese beiden Werte unter Edge Functions → Secrets ein und lade die Seite danach neu.",
      VAPID_PUBLIC: k.publicKey,
      VAPID_PRIVATE: k.privateKey,
    }, 503);
  }
  if (req.method !== "POST") return new Response("Nicht erlaubt", { status: 405, headers: cors });

  const secret = Deno.env.get("HOOK_SECRET");
  if (!secret || req.headers.get("x-hook-secret") !== secret) return new Response("Verboten", { status: 403 });
  if (!pub || !priv) return json({ error: "VAPID_PUBLIC / VAPID_PRIVATE fehlen" }, 500);

  const p = await req.json();
  const subs: Array<{ endpoint: string; p256dh: string; auth: string }> = Array.isArray(p.subs) ? p.subs.slice(0, 500) : [];
  const mail = Deno.env.get("GMX_USER");
  webpush.setVapidDetails(mail ? `mailto:${mail}` : SITE, pub, priv);
  const payload = JSON.stringify({
    title: String(p.title ?? "Kraftraum").slice(0, 80),
    body: String(p.body ?? "").slice(0, 240),
    url: String(p.url ?? ""),
    tag: p.tag ? String(p.tag).slice(0, 60) : undefined,
  });

  const gone: string[] = [];
  let sent = 0;
  const res = await Promise.allSettled(subs.map((s) =>
    webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: Math.min(Number(p.ttl) || 6 * 3600, 86400), urgency: "high" })
  ));
  res.forEach((r, i) => {
    if (r.status === "fulfilled") sent++;
    else {
      const code = (r.reason as { statusCode?: number })?.statusCode;
      if (code === 404 || code === 410) gone.push(subs[i].endpoint);
      else console.error("Push-Fehler", code, String((r.reason as Error)?.message ?? r.reason).slice(0, 200));
    }
  });
  if (gone.length) {
    await fetch(`${API}/rest/v1/rpc/push_gone`, {
      method: "POST",
      headers: { apikey: KEY, "Content-Type": "application/json" },
      body: JSON.stringify({ p_secret: secret, p_endpoints: gone }),
    }).catch(() => {});
  }
  return json({ sent, gone: gone.length, failed: subs.length - sent - gone.length });
});
