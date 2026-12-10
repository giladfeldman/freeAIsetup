// Failure modes of the alert code, driven by a KV fake that fails like the real one (test/fakekv.js).
// d-9c0eb2 (digest period), d-e86f3c (runDaily), d-cbeef2 (digest retry), d-c8ab43 (record lifetime), d-0b0fa8 (KV limits).
import { test } from "node:test";
import assert from "node:assert/strict";
import * as A from "../src/alerts.js";
import * as AE from "../src/admin-email.ts";
import worker from "../src/index.js";
import { faultyKv } from "./fakekv.js";

const REPORT = "FAIL  Python step            ImportError: DLL load failed\nFAIL  R step                 package statcheck not found\n";
const at = (iso) => new Date(iso);
const mkenv = (kv) => ({ LOGS: kv, ADMIN_NOTIFY_EMAIL: "admin@example.org", ADMIN_EMAIL_SESSION_FOLDER: "C:\\proj", ADMIN_LOG_URL: "https://dash.example/kv" });
const rep = (key, extra = {}) => ({ key, platform: "windows", version: "2026.11.12.1", country: "AT", body: REPORT, environment: "production", ...extra });
const mails = () => { const sent = []; return { sent, send: async (_e, m) => { sent.push(m); } }; };
const stateKeys = (kv) => [...kv.m.keys()].filter((k) => k.startsWith("alerts/state/"));
const promptOf = (text) => decodeURIComponent(/claude:\/\/code\/new\?q=([^&\s]+)/.exec(text.split("Start a session on this digest: ")[1])[1]);

// ---- d-9c0eb2 -----------------------------------------------------------------------------------------------
// mechanism: a timestamp shown where a whole day is meant. Siblings: the digest subject/header (dayMonth, days) and the
// "Days covered" health row already print days; the session prompt was the only raw-ISO print.
test("the digest session prompt names whole UTC days, also for a one-day window", () => {
  const d = AE.renderDigest({ app: "freeAIsetup", environment: "production", periodStart: "2026-11-30T00:00:00.000Z", periodEnd: "2026-11-30T00:00:00.000Z",
    open: [], resolved: [], noise: [], numbers: [], alertingHealth: [] }, { folder: "C:\\proj" });
  const p = promptOf(d.text);
  assert.match(p, /, 2026-11-30 to 2026-11-30: /);
  assert.doesNotMatch(p, /T00:00/);
});

// ---- d-e86f3c ------------------------------------------------------------------------------------------------
// mechanism: one failure inside a loop of independent units aborts the units after it, and a failure of a later step
// (stamp) is handled like a failure of an earlier one (send). Siblings: runDaily's environments, its issues (read,
// render, stamp), sendDigest's stamp and resolved writes.
async function twoIssues(kv, extra = {}) {
  const e = { ...mkenv(kv), ...extra };
  await A.onFailedReport(e, rep("k1"), at("2026-11-12T10:00:00Z"));
  await A.onFailedReport(e, rep("k2", { body: "FAIL  Quarto  not found" }), at("2026-11-12T10:05:00Z"));
  return e;
}
test("runDaily: one unreadable record does not block the others", async () => {
  const kv = faultyKv(); const e = await twoIssues(kv); const { sent, send } = mails();
  kv.m.set("alerts/state/production/0000bad", "{not json");
  const out = await A.runDaily(e, at("2026-11-13T06:00:00Z"), send);
  assert.equal(sent.length, 1);
  assert.match(sent[0].subject, /2 issues today/);
  assert.match(out.error, /0000bad/);                                       // recorded, not silent
  assert.match(JSON.parse(kv.m.get("alerts/meta")).lastError, /0000bad/);
});
test("runDaily: a failing environment does not stop production, which goes first", async () => {
  const kv = faultyKv(); const e = await twoIssues(kv, { ALERT_EMAILS_NON_PRODUCTION: "1" }); const { sent } = mails();
  await A.onFailedReport(e, rep("k3", { environment: "local" }), at("2026-11-12T10:00:00Z"));
  const send = async (_e, m) => { if (/LOCAL TEST/.test(m.subject)) throw new Error("SES refused local"); sent.push(m); };
  const out = await A.runDaily(e, at("2026-11-13T06:00:00Z"), send);
  assert.equal(sent.length, 1);
  assert.doesNotMatch(sent[0].subject, /LOCAL TEST/);
  assert.match(out.error, /SES refused local/);
});
test("runDaily: a stamp that fails after a successful send keeps the claim, so nothing is mailed twice", async () => {
  const kv = faultyKv(); const e = await twoIssues(kv); const { sent, send } = mails();
  kv.failPutKey = /^alerts\/state\//;
  const out = await A.runDaily(e, at("2026-11-13T06:00:00Z"), send);
  assert.equal(sent.length, 1);
  assert.match(out.error || JSON.stringify(out), /stamp|state/i);
  assert.notEqual(kv.m.get("alerts/claim/production"), "none");
  kv.failPutKey = null;
  await A.runDaily(e, at("2026-11-13T08:00:00Z"), send);   // same day, stamps still missing: the claim holds
  assert.equal(sent.length, 1);
});
test("runDaily: whichever KV put fails, one day never mails twice and a failed send is retried", async () => {
  for (let n = 1; n <= 6; n++) {
    const kv = faultyKv(); const e = await twoIssues(kv); const { sent, send } = mails();
    kv.puts = 0; kv.failPutAt = new Set([n]);
    await A.runDaily(e, at("2026-11-13T06:00:00Z"), send);
    await A.runDaily(e, at("2026-11-13T09:00:00Z"), send);
    assert.ok(sent.length <= 1, `put #${n} failing: mailed ${sent.length} times on one day`);
    kv.failPutAt = new Set();
    await A.runDaily(e, at("2026-11-14T06:30:00Z"), send);
    assert.ok(sent.length >= 1, `put #${n} failing: never mailed`);
  }
});

// ---- d-cbeef2 ------------------------------------------------------------------------------------------------
// mechanism: a periodic job tied to calendar days only, with its effects written before the act that justifies them.
// Siblings: the digest's resolved marks (written before the send), its stamp, its lastDigest.
test("a digest whose send failed is retried on the next cron day, resolved marks are written only after a successful send", async () => {
  const kv = faultyKv(); const e = mkenv(kv); const { sent, send } = mails();
  await A.onFailedReport(e, rep("k1"), at("2026-11-02T10:00:00Z"));
  let fail = true;
  const flaky = async (x, m) => { if (fail) throw new Error("SES down"); return send(x, m); };
  const r1 = await A.runScheduled(e, at("2026-12-01T06:00:00Z"), flaky);
  assert.match(r1.error, /SES down/);
  const key = stateKeys(kv)[0];
  assert.equal(JSON.parse(kv.m.get(key)).resolvedAt, null);              // old code: already marked resolved
  fail = false;
  const r2 = await A.runScheduled(e, at("2026-12-02T06:00:00Z"), flaky);   // not a digest day: the missed digest runs
  assert.equal(sent.length, 1);
  assert.match(sent[0].subject, /Fortnight digest/);
  assert.ok(r2.subject);
  assert.ok(JSON.parse(kv.m.get(key)).resolvedAt);
  await A.runScheduled(e, at("2026-12-03T06:00:00Z"), flaky);              // done: back to the daily mail, no second digest
  assert.equal(sent.length, 1);
  await A.runScheduled(e, at("2026-12-15T06:00:00Z"), flaky);
  assert.equal(sent.length, 2);
});
test("the cron job asks the gate to decide scheduled work (digest, or daily mail), not the calendar alone", async () => {
  const jobs = [];
  const ns = { jurisdiction: () => ns, idFromName: (n) => n, get: () => ({ fetch: async (r) => { jobs.push(await r.json()); return new Response("ok"); } }) };
  const w = []; await worker.scheduled({ scheduledTime: Date.parse("2026-12-02T06:00:00Z") }, { ...mkenv(faultyKv()), ALERTS: ns }, { waitUntil: (p) => w.push(p) });
  await Promise.all(w);
  assert.equal(jobs[0].kind, "scheduled");
});

// ---- d-c8ab43 ------------------------------------------------------------------------------------------------
// mechanism: a derived copy outlives its source. Siblings: every write of a state record (new report, mailed stamp,
// resolved mark) refreshed the TTL; the stored issue copies details (stack, message, source/country) of the report.
test("an issue record never outlives the report it was made from, on any write, and holds no country", async () => {
  const kv = faultyKv(); const e = mkenv(kv); const { send } = mails();
  await A.onFailedReport(e, rep("k1"), at("2026-11-12T10:00:00Z"));
  const key = stateKeys(kv)[0];
  assert.ok(A.STATE_TTL <= 180 * 24 * 3600);
  assert.ok(kv.ttl.get(key) <= 180 * 24 * 3600);
  assert.doesNotMatch(kv.m.get(key), /country|"AT"|\bAT\b/);
  await A.runDaily(e, at("2026-11-20T06:00:00Z"), send);                  // stamped 8 days after the report
  const left = (iso) => 180 * 24 * 3600 - (Date.parse(iso) - Date.parse("2026-11-12T10:00:00Z")) / 1000;   // what is left of the report's life
  assert.ok(kv.ttl.get(key) <= left("2026-11-20T06:00:00Z"), `stamp refreshed the TTL to ${kv.ttl.get(key)}`);
  await A.sendDigest(e, at("2026-12-15T06:00:00Z"), send);                // resolved mark, 33 days after
  assert.ok(kv.ttl.get(key) <= left("2026-12-15T06:00:00Z"), `resolved mark refreshed the TTL to ${kv.ttl.get(key)}`);
});
test("the deploy check's issue is resolved once mailed and does not claim to prove e-mail", async () => {
  const kv = faultyKv(); const e = mkenv(kv); const { sent, send } = mails();
  await A.onFailedReport(e, rep("k-d", { version: "DEPLOY-CHECK", body: "FAIL  Deploy check           not a student" }), at("2026-11-12T10:00:00Z"));
  await A.runDaily(e, at("2026-11-13T06:00:00Z"), send);
  assert.equal(sent.length, 1);
  assert.doesNotMatch(sent[0].text, /proves/);
  assert.ok(JSON.parse(kv.m.get(stateKeys(kv)[0])).resolvedAt);
  const d = await A.sendDigest(e, at("2026-11-15T06:00:00Z"), send);
  assert.equal(d.issues, 0);                                               // no longer listed as open
});

// ---- d-0b0fa8 ------------------------------------------------------------------------------------------------
// H7 gateFailed rewrote alerts/meta from the Worker, outside the Durable Object: a read-modify-write that can overwrite
// the gate's newer lastDigest/lastReport. Mechanism: two writers on one key. Fix: the Worker writes its own key.
test("a gate failure is recorded under its own key; alerts/meta (the gate's) is never touched by the Worker", async () => {
  const kv = faultyKv(); const e = { ...mkenv(kv), ALERTS: { jurisdiction() { throw new Error("gate down"); } } };
  kv.m.set("alerts/meta", JSON.stringify({ lastDigest: "2026-12-01T06:00:00.000Z" }));
  const before = kv.puts;
  const body = "FAIL  Python step  x";
  const r = await worker.fetch(new Request("https://box.example/upload?platform=windows&version=1&result=failed", { method: "POST", headers: { "x-freeaisetup": "1" }, body }), e, { waitUntil: (p) => p.catch?.(() => {}) , _p: [] });
  assert.equal(r.status, 200);
  await new Promise((res) => setTimeout(res, 20));
  assert.equal(kv.m.get("alerts/meta"), JSON.stringify({ lastDigest: "2026-12-01T06:00:00.000Z" }));
  assert.ok(kv.putLog.slice(before).some((k) => k.startsWith("alerts/gatefail")));
  // and the digest shows it
  const { sent, send } = mails();
  await A.sendDigest(e, at("2026-12-15T06:00:00Z"), send);
  assert.match(sent[0].text, /gate down/);
});
// H9 free-plan write budget: arithmetic, not a code path. A KV that refuses writes must give a clean refusal on /result.
test("KV out of writes: /result answers 503 'not stored' (never a false 'stored') and does not throw", async () => {
  const kv = faultyKv({ writeLimit: 0 });
  const ns = { jurisdiction: () => ns, idFromName: (n) => n, get: () => ({ fetch: async () => { await kv.put("results/x", "1"); return new Response("stored"); } }) };
  const raw = JSON.stringify({ v: 1, platform: "windows", outcome: "ok", stage: "done", mode: "first", parts: "", issues: [] });
  const r = await worker.fetch(new Request("https://box.example/result", { method: "POST", headers: { "x-freeaisetup": "1" }, body: raw }), { ...mkenv(kv), ALERTS: ns }, { waitUntil() {} });
  assert.equal(r.status, 503);
});
// H10 per-invocation KV operation limit (1,000: developers.cloudflare.com/kv/platform/limits): readStates read one key
// per issue record, without a bound.
test("a store with more issue records than one invocation can read still mails: reads are capped and rotate, the unread are said", async () => {
  const kv = faultyKv(); const e = mkenv(kv); const { sent, send } = mails();
  await A.onFailedReport(e, rep("k1"), at("2026-11-12T10:00:00Z"));
  const base = JSON.parse(kv.m.get(stateKeys(kv)[0]));
  for (let i = 0; i < 1200; i++) kv.m.set(`alerts/state/production/f${String(i).padStart(5, "0")}`, JSON.stringify({ ...base, fingerprint: `f${i}`, summary: `s${i}` }));
  kv.opLimit = 1000; kv.resetOps();
  const out = await A.runDaily(e, at("2026-11-13T06:00:00Z"), send);
  assert.equal(out.error, undefined, out.error);
  assert.equal(sent.length, 1);
  assert.ok(out.production.unread > 0);
  // rotation: over enough days, every record is read at least once
  const seen = new Set();
  for (let d = 0; d < 12; d++) {
    kv.resetOps();
    const r = await A.readStates(kv, "production", at(`2026-12-${String(d + 1).padStart(2, "0")}T06:00:00Z`));
    for (const x of r.out) seen.add(x.key);
  }
  assert.ok(seen.size >= 1200);
});

// groupIssuesBySummary kept the first record's explanation ("this is report K; arrived N times") for a merged entry
// whose count is the sum, so text and count disagreed.
test("merged issues say that they are merged, so the explanation's own count is not read as the total", () => {
  const mk = (n, key) => ({ app: "a", priority: "P2", summary: "same", explanation: `This is report ${key}; arrived ${n} times. `, event: "e", message: `Report key ${key}.`,
    firstSeen: "2026-11-12T10:00:00Z", lastSeen: "2026-11-12T10:00:00Z", count: n, fingerprint: key, environment: "production" });
  const [g] = AE.groupIssuesBySummary([mk(2, "A"), mk(3, "B")]);
  assert.equal(g.count, 5);
  assert.match(g.explanation, /5 reports in 2 records/);
});

// ---- deploy-check reports delete themselves ------------------------------------------------------------------------
// mechanism: a test record written to production with the same lifetime as a student's, so each deploy left keys to
// delete by hand. Members: the report key (upload), the issue record (new report, mailed stamp, resolved mark: all go
// through stateTtl), the result/count keys (a deploy check writes none).
test("a deploy check's report and issue record delete themselves after 3 days; a student's stay 180 days", async () => {
  const kv = faultyKv(); const e = { ...mkenv(kv), ALERTS: { jurisdiction() { throw new Error("gate down"); } } };
  const up = (version) => worker.fetch(new Request(`https://box.example/upload?platform=windows&version=${version}&result=failed`,
    { method: "POST", headers: { "x-freeaisetup": "1" }, body: "FAIL  Deploy check  not a student" }), e, { waitUntil() {} });
  assert.equal((await up("DEPLOY-CHECK")).status, 200);
  assert.equal((await up("2026.12.10.1")).status, 200);
  const ttlOf = (v) => [...kv.ttl].filter(([k]) => /^\d{4}-\d\d-\d\d\/windows\/failed\//.test(k)).map(([, t]) => t);
  assert.deepEqual(ttlOf().sort((a, b) => a - b), [A.DEPLOY_CHECK_TTL, A.KEEP_SECONDS]);
  const kv2 = faultyKv(); const e2 = mkenv(kv2); const { send } = mails();
  await A.onFailedReport(e2, rep("k-deploy", { version: "DEPLOY-CHECK", body: "FAIL  Deploy check  not a student" }), at("2026-12-10T10:00:00Z"));
  await A.onFailedReport(e2, rep("k-student"), at("2026-12-10T10:00:00Z"));
  await A.runDaily(e2, at("2026-12-11T06:00:00Z"), send);   // the mail stamps both records again
  const st = stateKeys(kv2).map((k) => [JSON.parse(kv2.m.get(k)).version, kv2.ttl.get(k)]);
  assert.equal(st.length, 2);
  for (const [v, t] of st) {
    if (v === "DEPLOY-CHECK") assert.ok(t <= A.DEPLOY_CHECK_TTL && t >= 60, `deploy check record ${t}`);
    else assert.ok(t > 170 * 24 * 3600, `student record ${t}`);
  }
});
