// Run: npm test   (node --test; no network, no Cloudflare, no SES: KV and the sender are fakes)
import { test } from "node:test";
import assert from "node:assert/strict";
import { parseFailures, onFailedReport, STEP_NAMES, sendDigest, environmentOf } from "../src/alerts.js";
import * as A from "../src/alerts.js";
import * as AE from "../src/admin-email.ts";
const { sessionUrl, sessionPrompt, renderIssueAlert, reviewGroupPrompt, renderDigest } = AE;

function fakeKv() {
  const m = new Map();
  return {
    m,
    async get(k) { return m.has(k) ? m.get(k) : null; },
    async put(k, v) { m.set(k, v); },
    async list({ prefix = "" } = {}) { return { keys: [...m.keys()].filter((k) => k.startsWith(prefix)).map((name) => ({ name })), list_complete: true }; },
  };
}
const REPORT = "== setup-report.txt ==\nOK    git                    git version 2.56\nFAIL  Python step            ImportError: DLL load failed while importing _extra\nFAIL  R step                 package statcheck not found\n";
const env = () => ({ LOGS: fakeKv(), ADMIN_NOTIFY_EMAIL: "admin@example.org", ADMIN_EMAIL_SESSION_FOLDER: "C:\\proj", ADMIN_LOG_URL: "https://dash.example/kv" });
const rep = (key, extra = {}) => ({ key, platform: "windows", version: "2026.11.12.1", country: "AT", body: REPORT, environment: "production", ...extra });

test("parseFailures reads every FAIL line with step and detail", () => {
  assert.deepEqual(parseFailures(REPORT), [
    { step: "Python step", detail: "ImportError: DLL load failed while importing _extra" },
    { step: "R step", detail: "package statcheck not found" },
  ]);
  assert.deepEqual(parseFailures("OK all good"), []);
});

// ---- admin email standard v2 (2026-11-29): the error path only records; ONE mail a day; the digest on the 1st and 15th ----
const at = (iso) => new Date(iso);
const mails = () => { const sent = []; return { sent, send: async (_e, m) => sent.push(m) }; };
const daily = (e, iso, send) => A.runDaily(e, at(iso), send);

test("a failed report is only recorded: the error path never sends; the daily run mails it in one standard mail with the session button", async () => {
  const e = env(); const { sent, send } = mails();
  const out = await onFailedReport(e, rep("2026-11-12/windows/failed/AAAAAA"), at("2026-11-12T10:00:00Z"), send);   // a sender passed here must stay unused
  assert.equal(out, "recorded");
  assert.equal(sent.length, 0);
  await daily(e, "2026-11-13T06:00:00Z", send);
  assert.equal(sent.length, 1);
  assert.match(sent[0].subject, /^\[P2 HIGH\] freeAIsetup · 1 issue today \(1 P2\)/);
  assert.match(sent[0].html, /claude:\/\/code\/new\?q=/);
  assert.match(sent[0].html, /folder=C%3A%5Cproj/);
  assert.match(sent[0].text, /windows setup failed at Python step, R step/);
  assert.match(sent[0].text, /2026-11-12\/windows\/failed\/AAAAAA/);   // the report key, so the session can fetch it
  assert.match(sent[0].text, /Users affected: 1 student/);
});

test("the same failure is one entry with its count; it is mailed again only when seen again, and never twice in one day", async () => {
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("2026-11-12/windows/failed/AAAAAA"), at("2026-11-12T10:00:00Z"));
  await onFailedReport(e, rep("2026-11-12/windows/failed/BBBBBB"), at("2026-11-12T12:00:00Z"));
  await daily(e, "2026-11-13T06:00:00Z", send);
  assert.equal(sent.length, 1);
  assert.match(sent[0].text, /2x since/);
  await daily(e, "2026-11-13T06:00:05Z", send);                       // a second cron run the same day: nothing
  await onFailedReport(e, rep("2026-11-13/windows/failed/CCCCCC"), at("2026-11-13T11:00:00Z"));
  await daily(e, "2026-11-13T18:00:00Z", send);                       // seen again, but the day's mail is out
  assert.equal(sent.length, 1);
  await daily(e, "2026-11-14T06:00:00Z", send);                       // standard v3: unchanged, so once, then weekly: not mailed
  assert.equal(sent.length, 1);
  await daily(e, "2026-11-20T06:00:00Z", send);                       // a week after its mail, seen again: mailed again with the count
  assert.equal(sent.length, 2);
  assert.match(sent[1].text, /3x since/);
  await daily(e, "2026-11-28T06:00:00Z", send);                       // not seen again: not mailed again
  assert.equal(sent.length, 2);
});

test("every due issue goes in ONE mail; records with the same summary are one entry with their counts added", async () => {
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k1", { body: "FAIL  Python step            error A" }), at("2026-11-12T10:00:00Z"));
  await onFailedReport(e, rep("k2", { body: "FAIL  Python step            error B" }), at("2026-11-12T10:01:00Z"));   // other fingerprint, same summary
  await onFailedReport(e, rep("k3", { body: "FAIL  Quarto                 not found" }), at("2026-11-12T10:05:00Z"));
  await daily(e, "2026-11-13T06:00:00Z", send);
  assert.equal(sent.length, 1);
  assert.match(sent[0].subject, /2 issues today \(2 P2\)/);
  const lines = sent[0].text.split("\n").filter((l) => /^P2 HIGH: /.test(l));
  assert.equal(lines.length, 2);
  assert.ok(lines.some((l) => /Python step/.test(l)) && lines.some((l) => /Quarto/.test(l)));
  assert.match(sent[0].text, /2x since/);                              // the two Python records, added
  assert.match(sent[0].text, /Start one session on all of these: claude:\/\//);
});

test("many issues still make one mail (no daily cap of 10), under Gmail's 100 KB", async () => {
  const e = env(); const { sent, send } = mails();
  const steps = [...STEP_NAMES].slice(0, 25);
  for (let i = 0; i < 25; i++) await onFailedReport(e, rep(`k${i}`, { body: `FAIL  ${steps[i]}              broke` }), at("2026-11-12T10:00:00Z"));
  await daily(e, "2026-11-13T06:00:00Z", send);
  assert.equal(sent.length, 1);
  assert.match(sent[0].subject, /25 issues today/);
  assert.ok(sent[0].html.length < 100_000, `mail is ${sent[0].html.length} bytes`);
});

test("a day with nothing due sends nothing at all (no all-clear), but the cron's last run is recorded", async () => {
  const e = env(); const { sent, send } = mails();
  await daily(e, "2026-11-13T06:00:00Z", send);
  assert.equal(sent.length, 0);
  assert.equal(JSON.parse(await e.LOGS.get("alerts/meta")).lastCron, "2026-11-13T06:00:00.000Z");
  await onFailedReport(e, rep("k1"), at("2026-11-13T07:00:00Z"));
  await daily(e, "2026-11-14T06:00:00Z", send);
  await daily(e, "2026-11-16T06:00:00Z", send);                       // mailed on the 14th, not seen again
  assert.equal(sent.length, 1);
});

test("the day's claim is atomic: a second run on the same day, even with a new issue, sends nothing; a failed send gives the claim back", async () => {
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k1"), at("2026-11-12T10:00:00Z"));
  await daily(e, "2026-11-13T06:00:00Z", send);
  await onFailedReport(e, rep("k2", { body: "FAIL  Quarto  not found" }), at("2026-11-13T06:00:01Z"));
  const second = await daily(e, "2026-11-13T06:00:02Z", send);
  assert.equal(sent.length, 1);
  assert.equal(second.production, "already mailed today");
  // the claim is older than 22 h the next day, so the new issue goes out then
  await daily(e, "2026-11-14T06:00:00Z", send);
  assert.equal(sent.length, 2);
  // a failed send: error recorded, claim given back, issue not stamped, the retry the same day sends it
  const e2 = env(); const m2 = mails();
  await onFailedReport(e2, rep("k1"), at("2026-11-12T10:00:00Z"));
  const failed = await daily(e2, "2026-11-13T06:00:00Z", async () => { throw new Error("SES answered 403"); });
  assert.match(failed.error, /SES answered 403/);
  assert.equal(JSON.parse(e2.LOGS.m.get("alerts/meta")).sendFailures, 1);
  await daily(e2, "2026-11-13T06:30:00Z", m2.send);
  assert.equal(m2.sent.length, 1);
});

test("non-production (local test) reports are recorded but not mailed unless opted in; production and test never share a mail", async () => {
  const e = env(); const { sent, send } = mails();
  const out = await onFailedReport(e, rep("k1", { environment: "local" }), at("2026-11-12T10:00:00Z"));
  assert.match(out, /not emailed \(local/);
  await onFailedReport(e, rep("k2", { body: "FAIL  Quarto  prod problem" }), at("2026-11-12T10:00:00Z"));
  await daily(e, "2026-11-13T06:00:00Z", send);
  assert.equal(sent.length, 1);                                         // production only
  assert.doesNotMatch(sent[0].subject, /LOCAL TEST/);
  assert.doesNotMatch(sent[0].text, /Python step/);                     // the local issue is not in the production mail
  // the opt-in: the test issue is mailed on its own, clearly marked
  e.ALERT_EMAILS_NON_PRODUCTION = "1";
  await daily(e, "2026-11-14T06:00:00Z", send);
  assert.equal(sent.length, 2);
  assert.match(sent[1].subject, /^\[LOCAL TEST - NOT PRODUCTION\] /);
  assert.match(sent[1].text, /Python step/);
});

test("the originator header decides the environment; students send none (= production)", () => {
  const h = (v) => ({ headers: new Headers(v ? { "x-freeaisetup-env": v } : {}) });
  assert.equal(environmentOf(h()), "production");
  assert.equal(environmentOf(h("local")), "local");
});

test("a failing sender never throws into the daily run and is recorded for the digest; the report stays on its issue", async () => {
  const e = env();
  await onFailedReport(e, rep("k1"), at("2026-11-12T10:00:00Z"));
  const out = await daily(e, "2026-11-13T06:00:00Z", async () => { throw new Error("SES answered 403"); });
  assert.match(out.error, /SES answered 403/);
  const meta = JSON.parse(await e.LOGS.get("alerts/meta"));
  assert.equal(meta.sendFailures, 1);
  const states = [...e.LOGS.m.keys()].filter((k) => k.startsWith("alerts/state/production/"));
  assert.equal(states.length, 1);
  assert.equal(JSON.parse(e.LOGS.m.get(states[0])).lastAlertedAt, null);
});

test("missing settings fail loudly (recorded), never a silent default recipient", async () => {
  const e = env(); delete e.ADMIN_NOTIFY_EMAIL;
  await onFailedReport(e, rep("k1"), at("2026-11-12T10:00:00Z"));
  const out = await A.runDaily(e, at("2026-11-13T06:00:00Z"));   // the real sender
  assert.match(out.error, /ADMIN_NOTIFY_EMAIL is not set/);
  assert.match(JSON.parse(await e.LOGS.get("alerts/meta")).lastError, /ADMIN_NOTIFY_EMAIL is not set/);
});

test("fortnight digest (1st/15th): counts reports since the last digest, lists open issues, takes the day's mail; a quiet digest still sends", async () => {
  const e = env(); const { sent, send } = mails();
  await e.LOGS.put("2026-11-09/windows/failed/AAAAAA", REPORT);
  await e.LOGS.put("2026-11-12/mac/failed/BBBBBB", REPORT);
  await e.LOGS.put("2026-10-01/mac/failed/OLDOLD", REPORT);   // before the period: not counted
  await onFailedReport(e, rep("2026-11-09/windows/failed/AAAAAA"), at("2026-11-09T10:00:00Z"));
  const r = await sendDigest(e, at("2026-11-15T06:00:00Z"), send);
  assert.equal(r.reports, 2);
  assert.equal(r.issues, 1);
  assert.match(sent[0].subject, /Fortnight digest .*1 open issue .*action required/);
  assert.match(sent[0].html, /Start a session on this whole digest/);
  assert.match(sent[0].html, /Sent on the 1st and 15th/);
  // the digest listed the issue, so it counts as mailed: the next daily run has nothing due
  await daily(e, "2026-11-16T06:00:00Z", send);
  assert.equal(sent.length, 1);
  // a quiet digest still sends; the issue was last seen 22 days before, so it is resolved and listed as such
  const quiet = await sendDigest(e, at("2026-12-01T06:00:00Z"), send);
  assert.equal(quiet.reports, 0);
  assert.match(sent[1].subject, /all quiet/);
  assert.match(sent[1].text, /RESOLVED \(1\)/);
});

test("on the 1st and 15th the daily mail stands down and the cron runs the digest; other days it runs the daily mail", async () => {
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k1"), at("2026-11-14T10:00:00Z"));
  const stood = await daily(e, "2026-11-15T06:00:00Z", send);
  assert.match(stood.skipped, /digest day/);
  assert.equal(sent.length, 0);
  assert.ok(A.isDigestDay(at("2026-12-01T06:00:00Z")) && A.isDigestDay(at("2026-11-15T06:00:00Z")));
  assert.ok(!A.isDigestDay(at("2026-11-14T06:00:00Z")) && !A.isDigestDay(at("2026-11-16T06:00:00Z")));
  await A.runScheduled(e, at("2026-11-15T06:00:00Z"), send);
  assert.match(sent[0].subject, /Fortnight digest/);
  await onFailedReport(e, rep("k2", { body: "FAIL  Quarto  not found" }), at("2026-11-15T20:00:00Z"));
  await A.runScheduled(e, at("2026-11-16T06:00:00Z"), send);
  assert.match(sent[1].subject, /1 issue today/);
});

test("how an issue leaves the open list: 14 days without a new report resolves it, a new report reopens it and it is mailed again", async () => {
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k1"), at("2026-11-02T10:00:00Z"));
  await daily(e, "2026-11-03T06:00:00Z", send);
  const d1 = await sendDigest(e, at("2026-11-15T06:00:00Z"), send);   // 13 days since the last report: still open
  assert.equal(d1.issues, 1);
  assert.match(sent[1].subject, /1 open issue/);
  const d2 = await sendDigest(e, at("2026-12-01T06:00:00Z"), send);   // 29 days: resolved
  assert.equal(d2.issues, 0);
  assert.match(sent[2].subject, /0 open issues .*all quiet/);
  assert.match(sent[2].html, /Issues resolved/);
  const key = [...e.LOGS.m.keys()].find((k) => k.startsWith("alerts/state/production/"));
  assert.ok(JSON.parse(e.LOGS.m.get(key)).resolvedAt);
  const out = await onFailedReport(e, rep("k2"), at("2026-12-03T10:00:00Z"));
  assert.equal(out, "recorded (reopened)");
  assert.equal(JSON.parse(e.LOGS.m.get(key)).resolvedAt, null);
  await daily(e, "2026-12-04T06:00:00Z", send);
  assert.equal(sent.length, 4);
  assert.match(sent[3].subject, /1 issue today/);
});

// the class of "a cut leaves half an emoji": every place the renderer cuts text at 300 characters, and the dates
test("an emoji across character 300 of an error message does not break the alert link or the daily mail", async () => {
  const msg = "Report key k1. Python step: " + "a".repeat(271) + "\u{1F600} tail";   // the emoji starts at index 299
  const issue = { app: "freeAIsetup", priority: "P2", summary: "s", explanation: "e", event: "x", message: msg, errorClass: "windows",
    firstSeen: "2026-11-12T10:00:00Z", lastSeen: "2026-11-12T10:00:00Z", count: 1, fingerprint: "abc", environment: "production" };
  assert.doesNotThrow(() => sessionUrl(sessionPrompt(issue), "C:\\proj"));
  assert.doesNotThrow(() => renderIssueAlert(issue, { folder: "C:\\proj" }));
  assert.doesNotThrow(() => reviewGroupPrompt({ issue, facts: [] }, "2026-11", "production"));
  assert.equal(AE.headChars("a".repeat(299) + "\u{1F600}b", 300), "a".repeat(299) + "\u{1F600}");
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k1", { body: "FAIL  Python step            " + "a".repeat(271) + "\u{1F600} tail" }), at("2026-11-12T10:00:00Z"));
  const out = await daily(e, "2026-11-13T06:00:00Z", send);
  assert.equal(out.error, undefined);
  assert.equal(sent.length, 1);
});

test("digest dates read '5 Sep', not the ICU 'Sept'", () => {
  assert.equal(AE.dayMonth("2026-09-05T10:00:00Z"), "5 Sep");
  assert.equal(AE.dayMonth("2026-12-31T23:30:00Z"), "1 Jan");   // Vienna time, like the digest
  const d = renderDigest({ app: "freeAIsetup", environment: "production", periodStart: "2026-09-05T10:00:00Z", periodEnd: "2026-09-19T10:00:00Z",
    open: [], resolved: [], noise: [], numbers: [], alertingHealth: [] }, { folder: "C:\\proj" });
  assert.match(d.subject, /5 Sep–19 Sep/);
  assert.doesNotMatch(d.subject, /Sept/);
});

// since d-cbeef2 the cron sends one "scheduled" job and the gate picks daily mail or digest (runScheduled: calendar days
// above, overdue digests in test/robust.test.js)
test("the cron hands every day to the gate as one scheduled job", async () => {
  const jobs = [];
  const ns = { jurisdiction: () => ns, idFromName: (n) => n, get: () => ({ fetch: async (r) => { jobs.push(await r.json()); return new Response("ok"); } }) };
  const w = []; const ctx = { waitUntil: (p) => w.push(p) };
  for (const t of ["2026-11-12T06:00:00Z", "2026-11-15T06:00:00Z", "2026-12-01T06:00:00Z", "2026-12-02T06:00:00Z"]) {
    await worker.scheduled({ scheduledTime: Date.parse(t) }, { ...env(), ALERTS: ns }, ctx);
  }
  await Promise.all(w);
  assert.deepEqual(jobs.map((j) => j.kind), ["scheduled", "scheduled", "scheduled", "scheduled"]);
});

// ---- added 2026-11-12: every stop reaches the log box, Mac log lines parse, success counts ----
import worker from "../src/index.js";

test("parseFailures also reads the Mac log (indented, coloured, detail in brackets) and the installers' reports, once per step", () => {
  const mac = "  \x1b[31mFAIL\x1b[0m  Free disk space  (3 GB free, 8 GB needed)\n";
  assert.deepEqual(parseFailures(mac), [{ step: "Free disk space", detail: "3 GB free, 8 GB needed" }]);
  const inst = "== installer (install.ps1) ==\nFAIL  Installer download  no source gave a signed file list\n";
  assert.deepEqual(parseFailures(inst), [{ step: "Installer download", detail: "no source gave a signed file list" }]);
  const twice = "FAIL  R step                 see log\n== setup log ==\nFAIL  R step  see log\n";
  assert.equal(parseFailures(twice).length, 1);
});

test("the deploy check's issue says it is the deploy check, not a student", async () => {
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k-deploy", { version: "DEPLOY-CHECK", body: "FAIL  Deploy check           not a student" }), new Date("2026-11-12T10:00:00Z"));
  await daily(e, "2026-11-13T06:00:00Z", send);
  assert.match(sent[0].text, /deploy's own confirming check, not a student/);
  assert.doesNotMatch(sent[0].text, /A student's/);
});

// The session button carries only summary, message and stack, not the explanation: a deploy check named only in the
// explanation reached the owner's session as a plain P2 failure to investigate (alert 2ccb1ebdd97e, 2026-12-11).
test("the deploy check is named as such in the subject, the card and the session button; a student's report is not", async () => {
  const e = env(); const { sent, send } = mails();
  const body = "FAIL  Deploy check           not a student - deploy confirmation 3abb7b95-a2b0-44a8-96ea-c43f3b95598c";
  await onFailedReport(e, rep("k-deploy", { version: "DEPLOY-CHECK", body }), new Date("2026-12-10T13:10:00Z"));
  await onFailedReport(e, rep("k-student"), new Date("2026-12-10T14:00:00Z"));
  await daily(e, "2026-12-11T06:00:00Z", send);
  const m = sent[0];
  const prompts = [...m.html.matchAll(/claude:\/\/code\/new\?q=([^&"]+)/g)].map((x) => decodeURIComponent(x[1])).filter((p) => p.includes("\nSummary: "));
  assert.equal(prompts.length, 2);
  const deploy = prompts.filter((p) => /DEPLOY-CHECK/.test(p));
  const student = prompts.filter((p) => !/DEPLOY-CHECK/.test(p));
  assert.equal(deploy.length, 1); assert.equal(student.length, 1);
  assert.match(deploy[0], /Summary: Deploy check, not a student \(no action needed\)/);
  assert.doesNotMatch(student[0], /Deploy check, not a student/);
  assert.match(m.text, /Deploy check, not a student \(no action needed\): windows setup failed/);
});

// Owner decision 2026-12-13: the deploy check is P3 MEDIUM, not P2 HIGH (it never needs action), but still mailed
// (P4 is never mailed, and the mail is what the check proves). A student's failure stays P2 and leads a mixed mail.
test("the deploy check is P3 and still mailed; a student's failure on the same day keeps the mail P2", async () => {
  const body = "FAIL  Deploy check           not a student - deploy confirmation x";
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k-deploy", { version: "DEPLOY-CHECK", body }), new Date("2026-12-10T13:10:00Z"));
  await daily(e, "2026-12-11T06:00:00Z", send);
  assert.equal(sent.length, 1);
  assert.match(sent[0].subject, /^\[P3 MEDIUM\] freeAIsetup · 1 issue today/);
  const e2 = env(); const m2 = mails();
  await onFailedReport(e2, rep("k-deploy", { version: "DEPLOY-CHECK", body }), new Date("2026-12-10T13:10:00Z"));
  await onFailedReport(e2, rep("k-student"), new Date("2026-12-10T14:00:00Z"));
  await daily(e2, "2026-12-11T06:00:00Z", m2.send);
  assert.match(m2.sent[0].subject, /^\[P2 HIGH\] freeAIsetup · 2 issues today/);
});

const ctx = () => { const w = []; return { w, waitUntil: (p) => w.push(p) }; };
const post = (path, headers = {}, body = "") => new Request(`https://box.example${path}`, { method: "POST", headers: { "x-freeaisetup": "1", ...headers }, body });

test("/count stores one key per success with platform and version only, and the environment from the header", async () => {
  const e = env();
  const r = await worker.fetch(post("/count?platform=windows&version=2026.11.12.1"), e, ctx());
  assert.equal(r.status, 200);
  await worker.fetch(post("/count?platform=mac&version=2026.11.12.1", { "x-freeaisetup-env": "local" }), e, ctx());
  const keys = [...e.LOGS.m.keys()];
  assert.equal(keys.filter((k) => /^stats\/production\/\d{4}-\d{2}-\d{2}\/windows\/[0-9a-f]{8}$/.test(k)).length, 1);
  assert.equal(keys.filter((k) => k.startsWith("stats/local/")).length, 1);
  assert.equal(e.LOGS.m.get(keys.find((k) => k.startsWith("stats/production/"))), "");   // no content at all
});

test("/count refuses requests without the header or with an unknown platform", async () => {
  const e = env();
  assert.equal((await worker.fetch(new Request("https://box.example/count?platform=windows", { method: "POST" }), e, ctx())).status, 400);
  assert.equal((await worker.fetch(post("/count?platform=amiga"), e, ctx())).status, 400);
  assert.equal(e.LOGS.m.size, 0);
});

test("the digest reports successful installs counted by older setups in its period by platform, production only", async () => {
  const e = env(); const sent = [];
  await e.LOGS.put("stats/production/2026-11-08/windows/aaaaaaaa", "");
  await e.LOGS.put("stats/production/2026-11-13/windows/bbbbbbbb", "");
  await e.LOGS.put("stats/production/2026-11-14/mac/cccccccc", "");
  await e.LOGS.put("stats/local/2026-11-13/mac/dddddddd", "");          // a test: not counted
  await e.LOGS.put("stats/production/2026-11-07/mac/eeeeeeee", "");     // the day before the week: not counted
  await e.LOGS.put("stats/production/2026-11-15/mac/ffffffff", "");     // today, still filling: next week
  await e.LOGS.put("alerts/meta", JSON.stringify({ lastDigest: "2026-11-08T06:00:00Z" }));   // the previous digest: its period starts on the 8th
  const r = await sendDigest(e, new Date("2026-11-15T06:00:00Z"), async (_e, m) => sent.push(m));
  assert.equal(r.installs, 3);
  assert.match(sent[0].text, /windows 2, mac 1/);
});

// Review 2026-12-01 (Opus seat + reproduced): two members of "a mail state decided by comparing clocks / windows"
test("an issue resolved once is listed under Resolved in ONE digest, not in the next one too", async () => {
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k1"), at("2026-11-02T10:00:00Z"));
  await daily(e, "2026-11-03T06:00:00Z", send);
  await sendDigest(e, at("2026-11-15T06:00:00Z"), send);
  await sendDigest(e, at("2026-12-01T06:00:00Z"), send);   // resolves it
  await sendDigest(e, at("2026-12-15T06:00:00Z"), send);   // must not list it again
  assert.match(sent[2].text, /RESOLVED \(1\)/i);
  assert.match(sent[3].text, /RESOLVED \(0\)/i);
  assert.match(sent[3].text, /Issues resolved: 0/);
});

test("due-ness follows the report count, not two clocks: a report recorded around the cron's nominal time is mailed exactly once", async () => {
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k1"), at("2026-11-12T10:00:00Z"));
  await daily(e, "2026-11-13T06:00:00Z", send);
  // recorded 30 s after the nominal 06:00 but before the (delayed) job runs: that job mails it, tomorrow must not repeat it
  await onFailedReport(e, rep("k2"), at("2026-11-20T06:00:30Z"));
  await daily(e, "2026-11-20T06:00:00Z", send);
  assert.equal(sent.length, 2);
  await daily(e, "2026-11-21T06:00:00Z", send);
  assert.equal(sent.length, 2, "the same report was mailed twice");
  // the other direction: recorded at 05:59:59 but processed after the 06:00 job: the next weekly run mails it
  await daily(e, "2026-11-27T06:00:00Z", send);
  await onFailedReport(e, rep("k3"), at("2026-11-27T05:59:59Z"));
  await daily(e, "2026-12-04T06:00:00Z", send);
  assert.equal(sent.length, 3, "a report recorded just before the cron time was never mailed");
});

test("the admin link comes from today's setting, not the one saved with the issue (d-a00dc1: the store moved to the EU)", async () => {
  const e = env(); const { sent, send } = mails();
  e.ADMIN_LOG_URL = "https://dash.example/old-namespace";
  await onFailedReport(e, rep("2026-11-12/windows/failed/AAAAAA"), at("2026-11-12T10:00:00Z"));
  e.ADMIN_LOG_URL = "https://dash.example/eu-namespace";                // the setting is corrected after the issue was saved
  await daily(e, "2026-11-13T06:00:00Z", send);
  assert.equal(sent.length, 1);
  assert.match(sent[0].text, /eu-namespace/);
  assert.doesNotMatch(sent[0].text + sent[0].html, /old-namespace/);
  await A.runDigest(e, at("2026-11-15T06:00:00Z"), send);              // the fortnight digest lists the same open issue
  assert.equal(sent.length, 2);
  assert.doesNotMatch(sent[1].text + sent[1].html, /old-namespace/);
});
