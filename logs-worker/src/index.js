// Receives a student's setup log (only after the student said yes) and keeps it for 180 days.
// Write-only: there is no way to read logs through this address. The teacher reads them with
// `wrangler kv key list/get` using his own Cloudflare login (see README.md).
// A failed report also triggers an admin alert email (src/alerts.js).
import { onFailedReport, environmentOf, runDigest, runDaily, runScheduled, KEEP_SECONDS, reportTtl, countKey, COUNT_TTL, COUNT_DAY_CAP, sendEmail, makeQueue, consistentKv,
  normalizeResult, storeResult, reserveKvWrites, RESULT_MAX_BYTES } from "./alerts.js";

const MAX_BYTES = 1_500_000;         // a full setup log is ~100-400 KB
// KEEP_SECONDS (180 days, src/alerts.js): reports are deleted automatically after it, and issue records never outlive it
const byteLength = (s) => new TextEncoder().encode(s).length;   // what is stored: a Chinese letter is one character, 3 bytes
const PLATFORMS = new Set(["windows", "mac", "linux", "codespace"]);

// All alert work runs in ONE Durable Object, one job at a time (d-09bd19; see src/alerts.js "One at a time").
// Created in the EU jurisdiction, like the KV store. It sleeps when idle: no always-on cost (free plan).
export class AlertGate {
  constructor(state, env) { this.state = state; this.env = env; this.queue = makeQueue(); this.send = sendEmail; }
  async fetch(req) {
    const job = await req.json();
    const env = { ...this.env, LOGS: consistentKv(this.env.LOGS, this.state.storage) };
    const now = new Date(job.now);
    // a run's result goes to the raw store (its key is new every time, nothing reads it back at once); its daily cap
    // counter lives in this object's own storage, so two runs at once cannot both pass the cap
    const out = await this.queue(async () => (job.kind === "scheduled" ? runScheduled(env, now, this.send)
      : job.kind === "digest" ? runDigest(env, now, this.send)
      : job.kind === "daily" ? runDaily(env, now, this.send)
      : job.kind === "quota" ? ((await reserveKvWrites(this.state.storage, job.n, now)) ? "ok" : "full")
      : job.kind === "result" ? storeResult(this.env.LOGS, this.state.storage, job.args, now)
      : onFailedReport(env, job.args, now, this.send)));
    return new Response(typeof out === "string" ? out : JSON.stringify(out));
  }
}
// async: any failure here is a rejected promise (recorded by gateFailed), never a thrown error that would turn the
// student's upload into an error 500 (seen in the local smoke 2026-11-13)
async function toGate(env, job) {
  if (!env.ALERTS) throw new Error("ALERTS binding (AlertGate Durable Object) missing in wrangler.toml");
  let ns;
  try { ns = env.ALERTS.jurisdiction("eu"); }
  catch (e) {   // only the local runtime (wrangler dev) lacks jurisdictions; anywhere else this is a real error
    if (!/not implemented in workerd/.test(String((e && e.message) || e))) throw e;
    console.warn("local runtime: Durable Object without the EU jurisdiction (wrangler dev cannot set it)");
    ns = env.ALERTS;
  }
  return ns.get(ns.idFromName("alerts")).fetch(new Request("https://alert-gate/", { method: "POST", body: JSON.stringify(job) }));
}

// The day's KV write budget (d-f81fa9): ask the gate for n writes BEFORE making them. false = the budget is used up, answer 503.
// A gate that cannot be reached lets the write through (KV's own refusal is caught and answered 503 too); local runs
// without the binding skip the check.
async function reserve(env, n) {
  if (!env.ALERTS) return true;
  try {
    const r = await toGate(env, { kind: "quota", now: new Date().toISOString(), n });
    const out = (await r.text()).trim();
    if (!r.ok || (out !== "ok" && out !== "full")) throw new Error(`gate answered ${r.status}: ${out.slice(0, 80)}`);
    return out === "ok";
  } catch (e) { console.error("quota gate:", String((e && e.message) || e).slice(0, 200)); return true; }
}
const FULL = () => new Response("full for today: the log box takes no more writes until tomorrow (UTC). Try again later.\n", { status: 503, headers: { "content-type": "text/plain" } });

async function gateFailed(env, what, e) {   // recorded for the digest, never silent
  const msg = `${new Date().toISOString()} ${what}: ${String((e && e.message) || e).slice(0, 300)}`;
  console.error(msg);
  // Its OWN key, never alerts/meta: that one is read-modified-written by the AlertGate, and a Worker doing the same
  // from outside could overwrite the gate's newer lastDigest/lastReport with a stale copy (d-0b0fa8). The digest reads both.
  try {
    let prev = {}; try { prev = JSON.parse((await env.LOGS.get("alerts/gatefail")) || "{}"); } catch { /* unreadable: start again */ }
    await env.LOGS.put("alerts/gatefail", JSON.stringify({ lastError: msg, count: (prev.count || 0) + 1 }), { expirationTtl: 400 * 24 * 3600 });
  } catch { /* KV down: nothing more we can do */ }
}

function code() {
  const a = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";   // no 0/O/1/I: easy to read aloud
  const b = crypto.getRandomValues(new Uint8Array(6));
  return Array.from(b, (x) => a[x % a.length]).join("");
}

export default {
  async fetch(req, env, ctx) {
    const url = new URL(req.url);
    if (req.method === "POST" && url.pathname === "/count") {
      // A successful install: only the platform and pack version arrive; no body, no name, no address is stored.
      if (req.headers.get("x-freeaisetup") !== "1") return new Response("missing header\n", { status: 400 });
      const platform = (url.searchParams.get("platform") || "").toLowerCase();
      if (!PLATFORMS.has(platform)) return new Response("bad platform\n", { status: 400 });
      const version = (url.searchParams.get("version") || "").replace(/[^0-9A-Za-z._-]/g, "").slice(0, 32);
      // Daily cap per environment and platform, so a broken or hostile caller cannot fill the store. Past the cap
      // the answer is the same ("counted"), but nothing is written. The cap counter is read and rewritten, so two
      // installs at the same moment may let one extra through; that is fine for a cap.
      const environment = environmentOf(req);
      const capKey = `countcap/${environment}/${new Date().toISOString().slice(0, 10)}/${platform}`;
      const sofar = Number((await env.LOGS.get(capKey)) || "0");
      if (sofar < COUNT_DAY_CAP) {
        if (!(await reserve(env, 2))) return FULL();   // two KV writes below
        try {
          await env.LOGS.put(countKey(environment, platform), "", { expirationTtl: COUNT_TTL, metadata: { version } });
          await env.LOGS.put(capKey, String(sofar + 1), { expirationTtl: 3 * 24 * 3600 });
        } catch (e) { await gateFailed(env, "count write", e); return FULL(); }   // KV refused (its daily limit): 503, never 500
      }
      return new Response("counted\n", { headers: { "content-type": "text/plain" } });
    }
    if (req.method === "POST" && url.pathname === "/result") {
      // The anonymous result of one setup run (setup-windows.ps1 Send-Result, setup-mac.sh send_result, the installers):
      // platform, version, coarse OS, parts chosen, and the FAIL/WARN step lines with names and home folders removed.
      // No name, no log, no install ID, no country. Past the daily cap the answer is "capped" and nothing is written.
      if (req.headers.get("x-freeaisetup") !== "1") return new Response("missing header\n", { status: 400 });
      const len = Number(req.headers.get("content-length") || "0");
      if (len > RESULT_MAX_BYTES) return new Response("too large\n", { status: 413 });
      const raw = await req.text();
      if (!raw || byteLength(raw) > RESULT_MAX_BYTES) return new Response("empty or too large\n", { status: 413 });
      let platform = "";
      try { platform = String(JSON.parse(raw).platform || "").toLowerCase(); } catch { /* normalizeResult says why */ }
      if (!PLATFORMS.has(platform)) return new Response("bad platform\n", { status: 400 });
      const { error, rec } = normalizeResult(raw, platform);
      if (error) return new Response(error + "\n", { status: 400 });
      try {
        const r = await toGate(env, { kind: "result", now: new Date().toISOString(), args: { environment: environmentOf(req), platform, rec } });
        const out = (await r.text()).trim();
        // "stored" only when the gate says so: an error page from the gate is a failure, never a success (Sol 2026-11-24)
        if (out === "full") return FULL();
        if (!r.ok || (out !== "stored" && out !== "capped")) throw new Error(`gate answered ${r.status}: ${out.slice(0, 80)}`);
        return new Response(out + "\n", { headers: { "content-type": "text/plain" } });
      } catch (e) {
        await gateFailed(env, "result gate", e);
        return new Response("not stored\n", { status: 503 });
      }
    }
    if (req.method !== "POST" || url.pathname !== "/upload") {
      return new Response("freeAIsetup log upload. Nothing to see here.\n", { status: 404 });
    }
    if (req.headers.get("x-freeaisetup") !== "1") return new Response("missing header\n", { status: 400 });
    const len = Number(req.headers.get("content-length") || "0");
    if (len > MAX_BYTES) return new Response("too large\n", { status: 413 });
    const body = await req.text();
    if (!body || byteLength(body) > MAX_BYTES) return new Response("empty or too large\n", { status: 413 });
    const platform = (url.searchParams.get("platform") || "").toLowerCase();
    const version = (url.searchParams.get("version") || "").replace(/[^0-9A-Za-z._-]/g, "").slice(0, 32);
    const result = (url.searchParams.get("result") || "").replace(/[^a-z-]/g, "").slice(0, 16);
    if (!PLATFORMS.has(platform)) return new Response("bad platform\n", { status: 400 });
    const day = new Date().toISOString().slice(0, 10);
    const id = code();
    const key = `${day}/${platform}/${result || "unknown"}/${id}`;
    // the report itself, plus (a failed one) its issue state and alert status written by the alert job: 1 + 3 KV writes
    if (!(await reserve(env, result === "failed" ? 4 : 1))) return FULL();
    try {
      await env.LOGS.put(key, body, {
        expirationTtl: reportTtl(version),   // KEEP_SECONDS, or 3 days for a deploy's own check
        metadata: { version, platform, result, country: req.cf?.country || "", bytes: body.length },
      });
    } catch (e) { await gateFailed(env, "upload write", e); return FULL(); }   // KV refused (its daily limit): 503, never 500
    if (result === "failed") {
      // The alert runs after the answer: the student gets the code at once, whatever SES does.
      ctx.waitUntil(toGate(env, { kind: "report", now: new Date().toISOString(),
        args: { key, platform, version, country: req.cf?.country || "", body, environment: environmentOf(req) } })
        .catch((e) => gateFailed(env, "alert gate", e)));
    }
    return new Response(id + "\n", { headers: { "content-type": "text/plain" } });
  },

  // Cron every day 06:00 UTC (wrangler.toml), admin email standard v2: on the 1st and 15th the fortnight digest, on every
  // other day the one issue mail (sent only when an issue is due). Both run in the AlertGate, one job at a time.
  async scheduled(event, env, ctx) {
    const now = new Date(event.scheduledTime);
    // the gate decides (runScheduled): the digest on the 1st/15th or when one is overdue, else the daily mail
    ctx.waitUntil(toGate(env, { kind: "scheduled", now: now.toISOString() })
      .catch((e) => gateFailed(env, "scheduled gate", e)));
  },
};
