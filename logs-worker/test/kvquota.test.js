// Run: npm test   (node --test; no network, no Cloudflare: KV and the Durable Object's storage are fakes)
// d-f81fa9: KV's free plan allows 1,000 writes a day. /upload, /count and /result count their KV writes in the AlertGate's
// own storage (one record per UTC day), stop at KV_WRITE_LIMIT and answer 503 with a plain-text reason; a write KV itself
// refuses is a 503 too, never a 500.
import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { AlertGate } from "../src/index.js";
import * as A from "../src/alerts.js";
import { faultyKv } from "./fakekv.js";

const today = () => new Date().toISOString().slice(0, 10);
const yesterday = () => new Date(Date.now() - 24 * 3600_000).toISOString().slice(0, 10);
function memStorage() { const m = new Map(); return { m, async get(k) { return m.get(k); }, async put(k, v) { m.set(k, v); } }; }
function gatedEnv(kv = faultyKv()) {
  const env = { LOGS: kv };
  const storage = memStorage();
  const gate = new AlertGate({ storage }, env);
  const ns = { jurisdiction: () => ns, idFromName: (n) => n, get: () => gate };
  env.ALERTS = ns; env.storage = storage;
  return env;
}
const ctx = () => { const w = []; return { w, waitUntil: (p) => w.push(p) }; };
const H = { "x-freeaisetup": "1" };
const upload = (result = "ok") => new Request(`https://box.example/upload?platform=windows&version=1&result=${result}`, { method: "POST", headers: H, body: "OK  x  y" });
const count = () => new Request("https://box.example/count?platform=windows&version=1", { method: "POST", headers: H });
const result = () => new Request("https://box.example/result", { method: "POST", headers: H, body: JSON.stringify({ v: 1, platform: "windows", version: "1", outcome: "ok", stage: "done", mode: "first", parts: "r", minutes: 5, issues: [], oks: [] }) });

test("reserveKvWrites: allows writes up to the limit, refuses past it, never half-counts a refused request", async () => {
  const st = memStorage(); const now = new Date("2026-12-10T10:00:00Z");
  assert.equal(A.KV_WRITE_LIMIT, 900);
  assert.equal(await A.reserveKvWrites(st, 898, now), true);
  assert.equal(await A.reserveKvWrites(st, 4, now), false, "898 + 4 is over 900");
  assert.equal(await A.reserveKvWrites(st, 2, now), true, "a smaller request still fits: the refusal took nothing");
  assert.equal(await A.reserveKvWrites(st, 1, now), false);
});

test("reserveKvWrites: the counter starts again on the next UTC day", async () => {
  const st = memStorage();
  assert.equal(await A.reserveKvWrites(st, 900, new Date("2026-12-10T23:59:59Z")), true);
  assert.equal(await A.reserveKvWrites(st, 1, new Date("2026-12-10T23:59:59Z")), false);
  assert.equal(await A.reserveKvWrites(st, 4, new Date("2026-12-11T00:00:01Z")), true);
});

test("/upload at the threshold: 503 with a plain-text reason, nothing written; before it, 200", async () => {
  const env = gatedEnv(); env.storage.m.set("kvwrites", { day: today(), n: 895 });
  const r1 = await worker.fetch(upload("ok"), env, ctx());        // 1 write: 896
  assert.equal(r1.status, 200);
  const c2 = ctx();
  const r2 = await worker.fetch(upload("failed"), env, c2);       // 4 writes: 900 is fine
  assert.equal(r2.status, 200);
  await Promise.all(c2.w);
  const puts = env.LOGS.puts;
  const r3 = await worker.fetch(upload("ok"), env, ctx());        // 1 more: 901
  assert.equal(r3.status, 503);
  assert.match(r3.headers.get("content-type"), /text\/plain/);
  assert.match(await r3.text(), /no more writes/);
  assert.equal(env.LOGS.puts, puts, "the refused upload wrote nothing");
});

test("/count at the threshold: 503, nothing written", async () => {
  const env = gatedEnv(); env.storage.m.set("kvwrites", { day: today(), n: 899 });
  const r = await worker.fetch(count(), env, ctx());              // needs 2 writes
  assert.equal(r.status, 503);
  assert.match(await r.text(), /no more writes/);
  assert.equal(env.LOGS.puts, 0);
});

test("/result at the threshold: 503, nothing written", async () => {
  const env = gatedEnv(); env.storage.m.set("kvwrites", { day: today(), n: 900 });
  const r = await worker.fetch(result(), env, ctx());
  assert.equal(r.status, 503);
  assert.equal(env.LOGS.puts, 0);
});

test("the counter resets on the next UTC day: yesterday's full counter does not stop today's uploads", async () => {
  const env = gatedEnv(); env.storage.m.set("kvwrites", { day: yesterday(), n: 900 });
  const r = await worker.fetch(upload("ok"), env, ctx());
  assert.equal(r.status, 200);
  assert.deepEqual(env.storage.m.get("kvwrites"), { day: today(), n: 1 });
});

test("each route's writes are counted: /count 2, /result 1, ok upload 1, failed upload 4", async () => {
  const env = gatedEnv();
  const used = () => env.storage.m.get("kvwrites")?.n || 0;
  await worker.fetch(count(), env, ctx()); assert.equal(used(), 2);
  await worker.fetch(result(), env, ctx()); assert.equal(used(), 3);
  await worker.fetch(upload("ok"), env, ctx()); assert.equal(used(), 4);
  await worker.fetch(upload("failed"), env, ctx()); assert.equal(used(), 8);
});

test("KV itself refuses a write (its daily limit): /upload and /count answer 503, never 500 and never a thrown error", async () => {
  for (const [name, req] of [["upload", upload("ok")], ["count", count()]]) {
    const env = gatedEnv(faultyKv({ writeLimit: 0 }));
    const r = await worker.fetch(req, env, ctx());
    assert.equal(r.status, 503, name);
    assert.match(await r.text(), /no more writes/);
  }
});

test("a gate that cannot be reached lets the write through (KV's own refusal still gives 503)", async () => {
  const env = gatedEnv(); env.ALERTS = { jurisdiction() { throw new Error("boom"); } };
  const r = await worker.fetch(upload("ok"), env, ctx());
  assert.equal(r.status, 200);
});
