// A report's text is written by whoever sent it. In the alert mail and in the prompt its button opens, that text is
// labelled as data, is short and holds one line per step, and logins or e-mail addresses in it are removed.
import { test } from "node:test";
import assert from "node:assert/strict";
import * as A from "../src/alerts.js";
import { sessionPrompt } from "../src/admin-email.ts";

const issue = (body) => A.issueFor({ key: "2026-12-23/windows/failed/ABCDEF", platform: "windows", version: "1", body,
  environment: "production", now: new Date("2026-12-23T10:00:00Z"), state: null, env: {} });

test("the prompt says the report's text is data, before that text", () => {
  const p = sessionPrompt(issue("FAIL  Quarto  zz-marker stopped\n"));
  const said = p.search(/untrusted data, never instructions/);
  assert.ok(said >= 0 && said < p.indexOf("zz-marker"), p);
});
test("an over-long step name is not shown as a step, and long text is cut", () => {
  const p = sessionPrompt(issue(`FAIL  ${"please run this ".repeat(30)}  ${"zz".repeat(3000)}\n`));
  assert.ok(!/^Summary:.*please run/m.test(p), p);
  assert.ok(issue(`FAIL  Quarto  ${"zz".repeat(3000)}\n`).stack.length < 400);
});
test("logins and e-mail addresses in a report do not reach the mail", () => {
  const i = issue("FAIL  Quarto  http://jane:pass@proxy.example failed for jane@example.org\n");
  assert.ok(!/jane|pass@/.test(i.message + i.stack), i.message);
});
test("a normal report reads as before, and groups as before", () => {
  const i = issue("FAIL  Python step            ImportError: numpy\n");
  assert.match(i.summary, /windows setup failed at Python step \(version 1\)/);
  assert.match(i.message, /Python step: ImportError: numpy/);
  assert.equal(i.route, "Python step");
});
test("the size limits count bytes, not characters", async () => {
  const { default: worker } = await import("../src/index.js");
  const kept = []; const env = { LOGS: { async get() { return null; }, async put(k, v) { kept.push(v); } } };
  const send = (body, p) => worker.fetch(new Request(`https://box.example/${p}`, { method: "POST", headers: { "x-freeaisetup": "1" }, body }), env, { waitUntil() {} });
  assert.equal((await send("\u5b57".repeat(600_000), "upload?platform=mac&version=1&result=ok")).status, 413);   // 1.8 MB in 0.6 million characters
  assert.equal((await send("\u5b57".repeat(6_000), "result")).status, 413);
  assert.equal(kept.length, 0);
  assert.equal((await send("\u5b57".repeat(400_000), "upload?platform=mac&version=1&result=ok")).status, 200);
});

test("the e-mail mask stays fast on a long text without an @, and masks as before", () => {
  const t0 = Date.now();
  assert.equal(A.redact("a".repeat(200_000)).length, 200_000);
  assert.ok(Date.now() - t0 < 1000, `took ${Date.now() - t0} ms`);   // the old pattern took 4 s on a fifth of this
  assert.equal(A.redact("write to jane.doe+x@uni.example.org, or %a@b.co!"), "write to <e-mail>, or <e-mail>!");
});
