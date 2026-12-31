// Does the free-AI add-on say when it cannot start? (d-1716fb: "no load-failure signal on a newer plugin API")
// Loads course-kit/.opencode/plugins/free-ai-switch.js with stand-in OpenCode objects; no OpenCode, no network.
//   node tests/free-ai-switch/addon_load.test.mjs
// Each case prints PASS/FAIL; the last line is "RESULT pass=N fail=M"; exit code 1 if any failed.
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { pathToFileURL } from "node:url"

const PLUGIN = process.env.MS_TEST_PLUGIN ||
  path.join(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, "$1")), "..", "..", "course-kit", ".opencode", "plugins", "free-ai-switch.js")
const T = fs.mkdtempSync(path.join(os.tmpdir(), "ms-addon-"))
let pass = 0, fail = 0
const check = (ok, what) => { console.log((ok ? "PASS " : "FAIL ") + what); ok ? pass++ : fail++ }
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

function fullCtx(over = {}) {
  const hooks = {}
  return {
    hooks,
    session: { hook: async (name, fn) => { hooks[name] = fn }, switchModel: async () => {}, prompt: async () => {},
      get: async () => ({}), ...(over.session || {}) },
    storage: { get: async () => undefined, set: async () => {}, ...(over.storage || {}) },
    model: { default: async () => undefined, ...(over.model || {}) },
  }
}

let n = 0
async function load(name, waitMs) { // a fresh copy of the add-on with its own state file
  const state = path.join(T, `${name}.json`)
  process.env.MS_FREE_AI_STATE = state
  process.env.MS_FREE_AI_FALLBACK = path.join(T, "none.json")
  process.env.MS_FREE_AI_LOAD_WAIT_MS = String(waitMs || 60_000)
  const mod = await import(pathToFileURL(PLUGIN).href + `?case=${++n}`)
  const read = () => { try { return JSON.parse(fs.readFileSync(state, "utf8")) } catch { return {} } }
  return { plugin: mod.default, read }
}

// 1. the OpenCode 2 interface it was written for: started, recorded as working, hooks registered
{
  const { plugin, read } = await load("ok")
  const ctx = fullCtx()
  await plugin.setup(ctx)
  check(read().addon && read().addon.ok === true, "1 a complete interface: state.addon.ok is true")
  check(["retry", "title", "prompt"].every((h) => typeof ctx.hooks[h] === "function"), "1 the three hooks are registered")
  // a later event write keeps the record
  await ctx.hooks.prompt({ sessionID: "s1" })
  check(read().addon && read().addon.ok === true, "1 the record survives the add-on's own later writes")
}
// 2. a newer interface without a function the add-on calls: no crash, a recorded reason naming what is missing
for (const [what, over] of [["session.hook", { session: { hook: undefined } }],
                            ["session.switchModel", { session: { switchModel: undefined } }],
                            ["storage.get", { storage: { get: undefined } }],
                            ["model.default", { model: { default: undefined } }]]) {
  const { plugin, read } = await load("missing-" + what)
  let threw = false
  try { await plugin.setup(fullCtx(over)) } catch { threw = true }
  const a = read().addon || {}
  check(!threw && a.ok === false && String(a.error).includes(what), `2 missing ${what}: recorded (${a.error})`)
}
// 3. a hook registration that throws (the interface exists but refuses the hook)
{
  const { plugin, read } = await load("throws")
  let threw = false
  try { await plugin.setup(fullCtx({ session: { hook: async () => { throw new Error("unknown hook retry") } } })) } catch { threw = true }
  const a = read().addon || {}
  check(!threw && a.ok === false && /unknown hook retry/.test(a.error), `3 a refused hook: recorded (${a.error})`)
}
// 4. imported but never started (OpenCode expects another export shape)
{
  const { read } = await load("never", 100)
  await sleep(400)
  const a = read().addon || {}
  check(a.ok === false && /never started/.test(a.error), `4 never started: recorded after the wait (${a.error})`)
}
// 5. control: started in time, the "never started" record does not overwrite the success
{
  const { plugin, read } = await load("intime", 150)
  await plugin.setup(fullCtx())
  await sleep(400)
  check(read().addon && read().addon.ok === true, "5 started in time: no later never-started record")
}
// 6. a state file another program left as JSON null, a number or a list (review 2026-12-05, d-77562c): read as
//    "nothing known", never a crash of the add-on's hooks
for (const [name, text] of [["null", "null"], ["number", "5"], ["list", "[1]"], ["text", '"x"']]) {
  const { plugin, read } = await load("state-" + name)
  fs.writeFileSync(process.env.MS_FREE_AI_STATE, text)
  // a chat on a built-in free model: the hooks read the state's limitedUntil
  const ctx = fullCtx({ session: { get: async () => ({ model: { providerID: "opencode", id: "x-free" } }) } })
  let threw = ""
  try {
    await plugin.setup(ctx)
    await ctx.hooks.prompt({ sessionID: "s1" })
    await ctx.hooks.title({ model: { providerID: "opencode", id: "x-free" }, messages: [] })
  } catch (e) { threw = String(e) }
  const last = String(read().lastEvent || "")
  check(!threw && !/failed/.test(last) && read().addon && read().addon.ok === true,
    `6 a state file holding ${name}: no crash (${threw || last || "ok"})`)
}
// 7. a new chat's title on a built-in free model is made from the first words, also while the free models are NOT used
//    up: OpenCode's own title request costs one request of the shared free count per chat (measured 2026-12-10 with
//    OpenCode 2.4.6: a two-message chat made 3 requests, 2 answers and 1 title; d-1bdb4e). A backup account's model
//    keeps OpenCode's own title.
{
  const { plugin } = await load("title")
  const ctx = fullCtx()
  await plugin.setup(ctx)
  const ev = { model: { providerID: "opencode", id: "deepseek-v4.1-flash-free" },
    messages: [{ role: "user", content: "Please   code the article in data folder now and save it" }] }
  await ctx.hooks.title(ev)
  check(ev.result === "Please code the article in data", `7 not used up: the title is the first words (${ev.result})`)
  const parts = { model: { providerID: "opencode", id: "x-free" }, messages: [{ role: "user", content: [{ type: "text", text: "Hello there" }] }] }
  await ctx.hooks.title(parts)
  check(parts.result === "Hello there", `7 a message in parts: its words (${parts.result})`)
  const empty = { model: { providerID: "opencode", id: "x-free" }, messages: [] }
  await ctx.hooks.title(empty)
  check(empty.result === "New chat", `7 no words: "New chat" (${empty.result})`)
  const own = { model: { providerID: "groq-free", id: "openai/gpt-oss-120b" }, messages: [{ role: "user", content: "Hi" }] }
  await ctx.hooks.title(own)
  check(own.result === undefined, "7 a backup account's model: OpenCode makes the title")
}
// 8. an OpenCode free model with its own daily count (SubQ Savant, d-01bb85) as the last backup: a chat on a used-up
//    built-in model moves to it; when it refuses for its own count it is marked used up and the chat moves on, and the
//    wait for the built-in models is not started again. An "opencode" entry without own_limit is never a backup.
{
  const { plugin, read } = await load("own-limit")
  const subq = { providerID: "opencode", modelID: "subq-savant-1.4-free", name: "SubQ Savant", free: true, own_limit: true }
  const fake = { providerID: "opencode", modelID: "big-pickle", name: "not own", free: true }
  fs.writeFileSync(process.env.MS_FREE_AI_FALLBACK, JSON.stringify([fake, subq]))   // the add-on reads it at each use
  const until = Date.now() + 3_600_000
  fs.writeFileSync(process.env.MS_FREE_AI_STATE, JSON.stringify({ limitedUntil: until }))
  let current = { providerID: "opencode", id: "deepseek-v4.1-flash-free" }
  const switched = [], prompts = []
  const ctx = fullCtx({ session: { get: async () => ({ model: current }),
    switchModel: async ({ model }) => { switched.push(model.providerID + "/" + model.id); current = model },
    prompt: async ({ text }) => { prompts.push(text) } } })
  await plugin.setup(ctx)
  await ctx.hooks.prompt({ sessionID: "s8" })
  check(switched.join() === "opencode/subq-savant-1.4-free", `8 used-up built-in model: moved to the own-count model (${switched})`)
  await ctx.hooks.prompt({ sessionID: "s8" })
  check(switched.length === 1, `8 a chat already on the own-count model stays there (${switched})`)
  const ev = { sessionID: "s8", attempt: 0, model: { providerID: "opencode", id: "subq-savant-1.4-free" },
    error: { type: "provider.free-limit", message: "Free usage limit reached." } }
  await ctx.hooks.retry(ev)
  await sleep(50)
  const st = read()
  check(ev.decision && ev.decision.retry === false, "8 its refusal is not retried")
  check((st.exhausted || {})["opencode/subq-savant-1.4-free"] > Date.now(), "8 its refusal marks it used up until tomorrow")
  check(st.limitedUntil === until, `8 the wait for the built-in models is not started again (${st.limitedUntil} vs ${until})`)
  check(/no free backup account is connected or all are used up/.test(String(st.lastEvent)), `8 nothing left: said so (${st.lastEvent})`)
  fs.rmSync(process.env.MS_FREE_AI_FALLBACK)
}
// 8b. a backup that is gone or refused in this region since the setup tested it (Muse Ember 1.1: "for a limited time",
//     "only in certain regions"): not retried, marked until tomorrow, and the chat moves to the next backup at once; the
//     wait for the built-in models is not started. A built-in model with the same error is left to OpenCode.
{
  const muse = { providerID: "opencode", modelID: "muse-ember-1.1-free", name: "Muse Ember 1.1", free: true, own_limit: true }
  const kilo = { providerID: "kilo-free", modelID: "kilo-auto/free", name: "Kilo", free: true, shared: true }
  const says = ["Upstream request failed: Model is unavailable.", "Model unavailable: opencode/muse-ember-1.1-free",
    "ProviderModelNotFoundError", "This model is not available in your region", "unsupported_country_region_territory",
    "User location is not supported for the API use."]
  for (const [i, message] of [...says, "Internal server error"].entries()) {
    const { plugin, read } = await load("gone-" + i)
    fs.writeFileSync(process.env.MS_FREE_AI_FALLBACK, JSON.stringify([muse, kilo]))
    const switched = [], prompts = []
    const ctx = fullCtx({ session: { switchModel: async ({ model }) => { switched.push(model.id) },
      prompt: async ({ text }) => { prompts.push(text) } } })
    await plugin.setup(ctx)
    const ev = { sessionID: "g" + i, attempt: 0, model: { providerID: "opencode", id: "muse-ember-1.1-free" }, error: { type: "unknown", message } }
    await ctx.hooks.retry(ev)
    const builtin = { sessionID: "b" + i, attempt: 0, model: { providerID: "opencode", id: "mimo-v2.6-flash-free" }, error: { type: "unknown", message } }
    await ctx.hooks.retry(builtin)
    await sleep(50)
    const st = read(), marked = (st.exhausted || {})["opencode/muse-ember-1.1-free"] > Date.now()
    if (i < says.length)
      check(ev.decision && ev.decision.retry === false && marked && switched.join() === "kilo-auto/free" && !st.limitedUntil
        && /no longer offered, or not in your region/.test(prompts[0] || "") && !builtin.decision, `8b "${message}": on to the next backup (${switched})`)
    else check(!ev.decision && !marked && !switched.length, `8b "${message}": an ordinary error is left to OpenCode (${switched})`)
  }
  fs.rmSync(process.env.MS_FREE_AI_FALLBACK)
}
// 8c. a backup that OpenCode no longer lists is skipped (OpenCode stops such a chat before any request, so no refusal is
//     ever seen); a listing that is short, empty or fails never leaves the student without a backup
{
  const muse = { providerID: "opencode", modelID: "muse-ember-1.1-free", name: "Muse Ember 1.1", free: true, own_limit: true }
  const groq = { providerID: "groq-free", modelID: "openai/gpt-oss-120b", name: "Groq", free: true }
  const M = { providerID: "opencode", id: "muse-ember-1.1-free" }, G = { providerID: "groq-free", id: "openai/gpt-oss-120b" }
  const D = { providerID: "opencode", id: "deepseek-v4.1-flash-free" }
  const cases = [["not listed: skipped", async () => ({ data: [D, G] }), G.id], ["listed: used", async () => ({ data: [D, M, G] }), M.id],
    ["the only one not listed: the next is tried", async () => ({ data: [D] }), G.id], ["an empty listing", async () => ({ data: [] }), M.id],
    ["a listing that fails", async () => { throw new Error("busy") }, M.id], ["an OpenCode without a listing", undefined, M.id]]
  for (const [i, [what, list, want]] of cases.entries()) {
    const { plugin } = await load("listed-" + i)
    fs.writeFileSync(process.env.MS_FREE_AI_FALLBACK, JSON.stringify([muse, groq]))
    const switched = []
    const ctx = fullCtx({ model: { list }, session: { get: async () => ({ location: { directory: "/x" } }), switchModel: async ({ model }) => { switched.push(model.id) } } })
    await plugin.setup(ctx)
    await ctx.hooks.retry({ sessionID: "l" + i, attempt: 0, model: D, error: { type: "provider.free-limit", message: "Free usage limit reached." } })
    await sleep(50)
    check(switched.join() === want, `8c ${what} (${switched})`)
  }
  // OpenCode's list is unfinished for its first 20-40 seconds and leaves out the services from the settings file: the
  // student's own account, first in the order, is used all the same, and a chat already on it stays there
  {
    const { plugin } = await load("listed-early")
    fs.writeFileSync(process.env.MS_FREE_AI_FALLBACK, JSON.stringify([groq, muse]))
    const switched = []
    let on = D
    const ctx = fullCtx({ model: { list: async () => ({ data: [D, M] }) }, session: { get: async () => ({ model: on }), switchModel: async ({ model }) => { on = model; switched.push(model.id) } } })
    await plugin.setup(ctx)
    await ctx.hooks.retry({ sessionID: "early", attempt: 0, model: D, error: { type: "provider.free-limit", message: "Free usage limit reached." } })
    await sleep(50)
    check(switched.join() === G.id, `8c an unfinished listing: the student's own account still comes first (${switched})`)
    await ctx.hooks.prompt({ sessionID: "early" })
    check(on.id === G.id, `8c an unfinished listing: a chat on the own account stays there (${on.id})`)
  }
  // a chat already on a backup that has left the list: its next message goes to the next backup
  const { plugin } = await load("listed-later")
  fs.writeFileSync(process.env.MS_FREE_AI_FALLBACK, JSON.stringify([muse, groq]))
  fs.writeFileSync(process.env.MS_FREE_AI_STATE, JSON.stringify({ limitedUntil: Date.now() + 3_600_000 }))
  let current = M, data = [D, M, G]
  const ctx = fullCtx({ model: { list: async () => ({ data }) }, session: { get: async () => ({ model: current }), switchModel: async ({ model }) => { current = model } } })
  await plugin.setup(ctx)
  await ctx.hooks.prompt({ sessionID: "later" })
  check(current.id === M.id, `8c a chat on a listed backup stays there (${current.id})`)
  data = [D, G]
  await ctx.hooks.prompt({ sessionID: "later" })
  check(current.id === G.id, `8c a chat on a backup that left the list moves on (${current.id})`)
  fs.rmSync(process.env.MS_FREE_AI_FALLBACK)
}
// 9. Kilo's keyless gateway (d-dc7307) as the very last backup: only a free Kilo model is ever a backup; the chat note
//    says it is shared and may keep what it is sent; a refusal marks it used up for an hour (its limit is hourly), not
//    until tomorrow.
{
  const { plugin, read } = await load("kilo")
  const kilo = { providerID: "kilo-free", modelID: "kilo-auto/free", name: "Kilo free gateway", free: true, shared: true }
  const paid = { providerID: "kilo-free", modelID: "deepseek/deepseek-v4-pro", name: "paid", free: true, shared: true }
  fs.writeFileSync(process.env.MS_FREE_AI_FALLBACK, JSON.stringify([paid, kilo]))
  fs.writeFileSync(process.env.MS_FREE_AI_STATE, JSON.stringify({ limitedUntil: Date.now() + 3_600_000 }))
  let current = { providerID: "opencode", id: "deepseek-v4.1-flash-free" }
  const switched = [], prompts = []
  const ctx = fullCtx({ session: { get: async () => ({ model: current }),
    switchModel: async ({ model }) => { switched.push(model.providerID + "/" + model.id); current = model },
    prompt: async ({ text }) => { prompts.push(text) } } })
  await plugin.setup(ctx)
  const ev0 = { sessionID: "s9", attempt: 0, model: { providerID: "opencode", id: "deepseek-v4.1-flash-free" },
    error: { type: "provider.free-limit", message: "Free usage limit reached." } }
  await ctx.hooks.retry(ev0)
  await sleep(50)
  check(switched.join() === "kilo-free/kilo-auto/free", `9 a paid Kilo model is never a backup; the free one is (${switched})`)
  check(prompts.length === 1 && /shared by everyone on this internet connection/.test(prompts[0]) && /may keep/.test(prompts[0])
    && !/your own free account/.test(prompts[0]), `9 the chat note says it is shared (${prompts[0]})`)
  const ev = { sessionID: "s9", attempt: 2, model: { providerID: "kilo-free", id: "kilo-auto/free" },
    error: { message: "429 Too Many Requests: rate limit" } }
  await ctx.hooks.retry(ev)
  await sleep(50)
  const left = ((read().exhausted || {})["kilo-free/kilo-auto/free"] || 0) - Date.now()
  check(ev.decision && ev.decision.retry === false && left > 3_000_000 && left <= 3_600_000,
    `9 its hourly limit marks it used up for an hour (${Math.round(left / 60000)} min)`)
  check(/this hour/.test(String(read().lastEvent)) || /used up/.test(String(read().lastEvent)), `9 said so (${read().lastEvent})`)
  fs.rmSync(process.env.MS_FREE_AI_FALLBACK)
}
// 10. going back to the built-in model: when the switch back fails the way back is kept and tried at the next message;
//     a remembered entry this add-on did not write (another provider, no model) is left out (outside audit 2026-12-27, N7)
{
  const { plugin } = await load("back")
  const mine = { providerID: "groq-free", modelID: "openai/gpt-oss-120b", name: "Groq", free: true }
  fs.writeFileSync(process.env.MS_FREE_AI_FALLBACK, JSON.stringify([mine]))
  const switched = [], kept = []
  let refuse = true
  const ctx = fullCtx({ storage: { get: async () => ({ b1: { providerID: "opencode", id: "mimo-v2.6-flash-free" },
      b2: { providerID: "openai", id: "gpt-6" }, b3: { providerID: "opencode" }, b4: null }), set: async (_k, v) => { kept.push(Object.keys(v)) } },
    session: { get: async () => ({ model: { providerID: "groq-free", id: "openai/gpt-oss-120b" } }),
      switchModel: async ({ sessionID, model }) => { if (refuse) throw new Error("busy"); switched.push(sessionID + ":" + model.id) } } })
  await plugin.setup(ctx)
  await ctx.hooks.prompt({ sessionID: "b1" })
  check(kept.length === 0 && switched.length === 0, `10 a failed switch back keeps the way back (${JSON.stringify(kept)})`)
  refuse = false
  await ctx.hooks.prompt({ sessionID: "b1" })
  check(switched.join() === "b1:mimo-v2.6-flash-free", `10 the next message goes back (${switched})`)
  for (const s of ["b1", "b2", "b3", "b4"]) await ctx.hooks.prompt({ sessionID: s })
  check(switched.length === 1, `10 no second switch, and foreign entries are never used (${switched})`)
  fs.rmSync(process.env.MS_FREE_AI_FALLBACK)
}
fs.rmSync(T, { recursive: true, force: true })
console.log(`RESULT pass=${pass} fail=${fail}`)
process.exit(fail ? 1 : 0)
