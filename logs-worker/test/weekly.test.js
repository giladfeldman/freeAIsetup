// Run: npm test   (node --test; no network, no Cloudflare, no SES)
// d-c73d8a: admin email standard v3 section 5, "an unchanged open issue is mailed once, then weekly unless worse".
import { test } from "node:test";
import assert from "node:assert/strict";
import { onFailedReport, runDaily } from "../src/alerts.js";
import * as A from "../src/alerts.js";
import { faultyKv } from "./fakekv.js";

const REPORT = "== setup-report.txt ==\nFAIL  Python step            ImportError: DLL load failed\n";
const at = (iso) => new Date(iso);
const mails = () => { const sent = []; return { sent, send: async (_e, m) => sent.push(m) }; };
const env = () => ({ LOGS: faultyKv(), ADMIN_NOTIFY_EMAIL: "admin@example.org", ADMIN_EMAIL_SESSION_FOLDER: "C:\\proj", ADMIN_LOG_URL: "https://dash.example/kv" });
const rep = (key) => ({ key, platform: "windows", version: "2026.12.1.1", country: "AT", body: REPORT, environment: "production" });
const day = (n) => `2026-12-${String(n).padStart(2, "0")}`;
const stateOf = (e) => JSON.parse(e.LOGS.m.get([...e.LOGS.m.keys()].find((k) => k.startsWith("alerts/state/production/"))));

test("a steady issue reported every day is mailed on day 1 and day 8 only", async () => {
  const e = env(); const { sent, send } = mails(); const mailedOn = [];
  for (let d = 1; d <= 16; d++) {
    await onFailedReport(e, rep(`${day(d)}/windows/failed/K${d}`), at(`${day(d)}T10:00:00Z`));
    const before = sent.length;
    await runDaily(e, at(`${day(d + 1)}T06:00:00Z`), send);   // the cron the next morning
    if (sent.length > before) mailedOn.push(d + 1);
  }
  assert.deepEqual(mailedOn, [2, 9, 16], "mailed the morning after the first report, then every 7 days");
});

test("an issue not seen again since its mail is not mailed again, even after a week", async () => {
  const e = env(); const { sent, send } = mails();
  await onFailedReport(e, rep("k1"), at("2026-12-01T10:00:00Z"));
  await runDaily(e, at("2026-12-02T06:00:00Z"), send);
  assert.equal(sent.length, 1);
  for (let d = 3; d <= 20; d++) await runDaily(e, at(`${day(d)}T06:00:00Z`), send);
  assert.equal(sent.length, 1);
});

test("a mailed issue records the priority it was mailed with (alertedPriority); an old record without it still works", async () => {
  const e = env(); const { send } = mails();
  await onFailedReport(e, rep("k1"), at("2026-12-01T10:00:00Z"));
  await runDaily(e, at("2026-12-02T06:00:00Z"), send);
  assert.equal(stateOf(e).alertedPriority, "P2");
  // a record from before v3: no alertedPriority, no countSinceAlert; a week later with a new report it is due, a day later not
  const old = { count: 3, mailedCount: 2, firstSeen: "2026-12-01T10:00:00Z", lastSeen: "2026-12-03T10:00:00Z", lastAlertedAt: "2026-12-02T06:00:00Z", issue: { priority: "P2" } };
  assert.equal(A.isDue(old, at("2026-12-03T06:00:00Z")), false);
  assert.equal(A.isDue(old, at("2026-12-09T06:00:00Z")), true);
});

test("isDue: a raised priority is mailed at once; a P4 never; resolved never; not seen again never", () => {
  const base = { count: 2, mailedCount: 1, countSinceAlert: 1, firstSeen: "2026-12-01T10:00:00Z", lastSeen: "2026-12-02T10:00:00Z",
    lastAlertedAt: "2026-12-02T06:00:00Z", alertedPriority: "P3", issue: { priority: "P3" } };
  const now = at("2026-12-03T06:00:00Z");
  assert.equal(A.isDue(base, now), false, "unchanged and a day old: not due");
  assert.equal(A.isDue({ ...base, issue: { priority: "P2" } }, now), true, "raised P3 to P2: due at once");
  assert.equal(A.isDue({ ...base, issue: { priority: "P1" }, alertedPriority: "P2" }, now), true);
  assert.equal(A.isDue({ ...base, issue: { priority: "P4" }, alertedPriority: "P4" }, at("2026-12-20T06:00:00Z")), false, "P4 never");
  assert.equal(A.isDue({ ...base, issue: { priority: "P4" }, lastAlertedAt: null, mailedCount: undefined }, now), false, "P4 never, even unmailed");
  assert.equal(A.isDue({ ...base, resolvedAt: "2026-12-02T12:00:00Z", issue: { priority: "P2" } }, now), false);
  assert.equal(A.isDue({ ...base, count: 1, mailedCount: 1, countSinceAlert: 0, lastSeen: "2026-12-02T05:00:00Z" }, at("2026-12-20T06:00:00Z")), false, "not seen again since the mail");
  assert.equal(A.isDue({ ...base, lastAlertedAt: null }, now), true, "never mailed: due");
});
