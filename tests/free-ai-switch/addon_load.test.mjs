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
fs.rmSync(T, { recursive: true, force: true })
console.log(`RESULT pass=${pass} fail=${fail}`)
process.exit(fail ? 1 : 0)
