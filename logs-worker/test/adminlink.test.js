// Run: npm test   (node --test; no network, no Cloudflare, no SES)
// d-c0e752: the "Open admin log" button must open in a browser after a sign-in. An API address that needs a token
// header (api.cloudflare.com/client/v4/...) opens to an error page, so it is never linked; a plain http:// link neither.
import { test } from "node:test";
import assert from "node:assert/strict";
import { onFailedReport, runDaily } from "../src/alerts.js";
import * as A from "../src/alerts.js";
import { faultyKv } from "./fakekv.js";

const REPORT = "== setup-report.txt ==\nFAIL  Python step            ImportError: DLL load failed\n";
const DASH = "https://dash.cloudflare.com/abc123/workers/kv/namespaces/def456";
const API = "https://api.cloudflare.com/client/v4/accounts/abc123/storage/kv/namespaces/def456/keys";

async function mailWith(url) {
  const sent = [];
  const env = { LOGS: faultyKv(), ADMIN_NOTIFY_EMAIL: "admin@example.org", ADMIN_EMAIL_SESSION_FOLDER: "C:\\proj", ADMIN_LOG_URL: url,
    SES_ACCESS_KEY_ID: "x", SES_SECRET_ACCESS_KEY: "y" };
  await onFailedReport(env, { key: "2026-12-10/windows/failed/abc", platform: "windows", version: "2026.12.9.1", body: REPORT,
    environment: "production" }, new Date("2026-12-10T08:00:00Z"));
  await runDaily(env, new Date("2026-12-11T06:00:00Z"), async (_e, m) => sent.push(m));   // the next morning's mail
  return sent.map((m) => `${m.html || ""}\n${m.text || ""}`).join("\n");
}

test("browserLogUrl keeps a dashboard page and drops token-only API addresses and plain http", () => {
  assert.equal(typeof A.browserLogUrl, "function", "alerts.js exports browserLogUrl");
  assert.equal(A.browserLogUrl(DASH), DASH);
  assert.equal(A.browserLogUrl(API), undefined);
  assert.equal(A.browserLogUrl("https://api.cloudflare.com/client/v4/x"), undefined);
  assert.equal(A.browserLogUrl("http://dash.cloudflare.com/x"), undefined);
  assert.equal(A.browserLogUrl("not a url"), undefined);
  assert.equal(A.browserLogUrl(""), undefined);
  assert.equal(A.browserLogUrl(undefined), undefined);
});

test("a failure mail links a dashboard page as the admin log", async () => {
  const mail = await mailWith(DASH);
  assert.ok(mail.includes(DASH), "the dashboard link is in the mail (control: the mail is built and sent)");
});

test("a failure mail never links an API address that needs a token", async () => {
  const mail = await mailWith(API);
  assert.ok(mail.length > 0, "a mail was sent (control)");
  assert.ok(!mail.includes("api.cloudflare.com"), "no API address in the mail");
});
