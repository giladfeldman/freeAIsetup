// MetaScience course: switch to your own free AI account when OpenCode's free models are used up.
//
// OpenCode's built-in free models count usage per internet address and per UTC day (OpenCode's server code, zen
// ipRateLimiter: one shared count for the default free models, a count of its own for a model with its own limit;
// a new address gets twice the daily count in its first week; the count starts again at 00:00 UTC).
// On a shared address (a GitHub Codespace, a big office network) that count is often used up early, and OpenCode then
// stops with "Free usage limit reached ... subscribe to OpenCode Go". This add-on notices that refusal and continues
// the same request with a free model from the student's own free account (OpenRouter, Groq, ...), saying so in the chat.
// When the free models are likely available again, new messages go back to them by themselves.
//
// Written for the OpenCode 2 plugin API (a default export with an id and setup(ctx)); OpenCode 1 plugins do not run in 2.
// OpenCode 2 has no setting that moves a chat to another provider when one refuses (its model-resolve hook stays inside
// the same provider), so this add-on is still needed.
//
// Reads:  ~/.config/metascience/free-ai-fallback.json  (written by the course setup: free models that answered its test)
// Writes: ~/.local/state/metascience/free-ai-state.json (what happened, read by the Codespace start page)
// Never chooses a paid model: it only uses what the setup tested and listed, and each entry must be marked free.
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

const HOME = os.homedir()
const FALLBACK_FILE = process.env.MS_FREE_AI_FALLBACK || path.join(HOME, ".config", "metascience", "free-ai-fallback.json")
const STATE_FILE = process.env.MS_FREE_AI_STATE || path.join(HOME, ".local", "state", "metascience", "free-ai-state.json")
const FREE_LIMIT = /free usage (exceeded|limit)|FreeUsageLimitError/i
// a backup account that is itself out of free requests (OpenRouter: "free-models-per-day", 429 rate limits)
const BACKUP_LIMIT = /rate.?limit|free-models-per|quota|too many requests|429/i
// a backup that stopped existing or is refused here since the setup tested it: a free offer that ended ("Model is
// unavailable"), or a student who travelled to a region where it is not offered. Another try cannot help
const BACKUP_GONE =
  /model\s?(is )?unavailable|model\s?not\s?found|not (available|supported|offered) in (your|this|certain|some)|unsupported_?\s?(country|region|location)|location is not supported/i
// try the built-in free models again after at most 3 hours (some limits are hourly); the test shortens it
const RECHECK_MS = Number(process.env.MS_FREE_AI_RECHECK_MS) > 0 ? Number(process.env.MS_FREE_AI_RECHECK_MS) : 3 * 3600_000

function readJSON(file, fallback) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"))
  } catch {
    return fallback
  }
}

let addon // this load's record (see recordLoad); every write keeps it
function writeState(state) {
  try {
    fs.mkdirSync(path.dirname(STATE_FILE), { recursive: true })
    // written beside it and moved into place: the start page never reads half a file
    const tmp = `${STATE_FILE}.${process.pid}.tmp`
    fs.writeFileSync(tmp, JSON.stringify(addon ? { ...state, addon } : state, null, 1))
    fs.renameSync(tmp, STATE_FILE)
  } catch {}
}

function nextUtcMidnight(now) {
  return Math.ceil((now + 1) / 86_400_000) * 86_400_000
}

// only entries the setup tested, marked free, and not from OpenCode's own (address-counted) free models, except one
// with its own daily count (own_limit, d-01bb85: the setup puts it last, after the student's own accounts)
function fallbacks() {
  const list = readJSON(FALLBACK_FILE, [])
  return (Array.isArray(list) ? list : []).filter(
    (m) =>
      m &&
      m.free === true &&
      typeof m.providerID === "string" &&
      typeof m.modelID === "string" &&
      (m.providerID !== "opencode" || (m.own_limit === true && m.modelID.endsWith("-free"))) &&
      !/anthropic|claude/i.test(m.providerID + "/" + m.modelID) &&
      // every OpenRouter provider ("openrouter" on OpenCode 1, the setup's "openrouter-free" on OpenCode 2): only ":free"
      (!/^openrouter/i.test(m.providerID) || m.modelID.endsWith(":free")) &&
      // Kilo's gateway (the setup's keyless "kilo-free", d-dc7307): only its free models ("kilo-auto/free", ":free")
      (!/^kilo/i.test(m.providerID) || /[/:]free$/.test(m.modelID)),
  )
}

const key = (providerID, modelID) => `${providerID}/${modelID}`
const errorText = (error) => {
  if (!error) return ""
  const body = error.response && typeof error.response.body === "string" ? error.response.body : ""
  return `${error.type || ""} ${error.message || ""} ${body}`
}

// Did the add-on start? A newer OpenCode with another add-on interface would otherwise drop it without a word (a
// plugin error goes only to OpenCode's own log). Each load writes state.addon = {ok, error, at}; the Codespace start
// page shows a failure. An add-on that OpenCode imported but never started is recorded after a minute.
const API = ["session.hook", "session.switchModel", "session.prompt", "session.get", "storage.get", "storage.set", "model.default"]
function missingApi(ctx) {
  return API.filter((name) => {
    const [a, b] = name.split(".")
    return !(ctx && ctx[a] && typeof ctx[a][b] === "function")
  })
}
function recordLoad(ok, error) {
  addon = { ok, ...(error ? { error: String(error).slice(0, 300) } : {}), at: new Date().toISOString() }
  writeState(readJSON(STATE_FILE, {}))
}
let started = false
const LOAD_WAIT_MS = Number(process.env.MS_FREE_AI_LOAD_WAIT_MS) > 0 ? Number(process.env.MS_FREE_AI_LOAD_WAIT_MS) : 60_000
const notStarted = setTimeout(() => {
  if (!started) recordLoad(false, "OpenCode loaded the add-on but never started it (its add-on interface has changed)")
}, LOAD_WAIT_MS)
if (notStarted && typeof notStarted.unref === "function") notStarted.unref()

export default {
  id: "metascience.free-ai-switch",
  async setup(ctx) {
    started = true
    const missing = missingApi(ctx)
    if (missing.length) {
      recordLoad(false, `this OpenCode lacks ${missing.join(", ")}: the switch to a backup account is off`)
      return
    }
    try {
      await register(ctx)
      recordLoad(true)
    } catch (e) {
      recordLoad(false, `could not start: ${e && e.message ? e.message : e}`)
    }
  },
}

async function register(ctx) {
  {
    // another program may have left the file as JSON null, a number or a list: read as "nothing known" (d-77562c)
    let state = readJSON(STATE_FILE, {})
    if (!state || typeof state !== "object" || Array.isArray(state)) state = {}
    const switching = new Set() // sessions being moved right now
    // session -> the built-in free model it was moved away from (to move it back later). Kept in the add-on's own
    // OpenCode storage: a chat keeps its model across restarts, so the list must survive them too
    const moved = new Map()
    try {
      const saved = await ctx.storage.get("moved")
      if (saved && typeof saved === "object") for (const [id, ref] of Object.entries(saved))
        if (ref && ref.providerID === "opencode" && typeof ref.id === "string" && ref.id) moved.set(id, ref) // only what this add-on writes
    } catch {}
    const rememberMoved = () => ctx.storage.set("moved", Object.fromEntries(moved)).catch(() => {})

    const limited = () => (state.limitedUntil || 0) > Date.now()
    const exhausted = (providerID, modelID) => (state.exhausted || {})[key(providerID, modelID)] > Date.now()
    // the models OpenCode lists now ("provider/model"); undefined when it cannot say. A backup whose free offer ended
    // leaves this list, and OpenCode then stops the chat before any request, so the retry hook never hears of it
    // ("Model unavailable: ...", OpenCode 2.4.2 and 2.6.5, 2026-12-22)
    async function listedNow(sessionID) {
      try {
        const info = await ctx.session.get({ sessionID })
        const res = await ctx.model.list(info && info.location ? { location: { directory: info.location.directory } } : undefined)
        const data = res && res.data
        return Array.isArray(data) && data.length ? new Set(data.map((m) => key(m.providerID, m.id))) : undefined
      } catch {
        return undefined
      }
    }
    // gone = its service is in the list and the model is not. For its first 20-40 seconds OpenCode's list is unfinished and
    // leaves out whole services from the settings file (the student's own accounts; measured 2026-12-22, 2.4.2 and 2.6.6):
    // a missing service says nothing, so the student's own account keeps its place before the shared backups
    const goneFrom = (listed, providerID, modelID) =>
      Boolean(listed) && !listed.has(key(providerID, modelID)) && [...listed].some((k) => k.startsWith(providerID + "/"))
    const unlisted = async (sessionID, ref) => goneFrom(await listedNow(sessionID), ref.providerID, ref.id)
    // the first backup with free use left that is not gone; when all seem gone, the first one is tried all the same
    async function pick(sessionID) {
      const left = fallbacks().filter((m) => !exhausted(m.providerID, m.modelID))
      if (!left.length) return undefined
      const listed = await listedNow(sessionID)
      return left.find((m) => !goneFrom(listed, m.providerID, m.modelID)) || left[0]
    }
    const isBackup = (ref) => fallbacks().some((m) => m.providerID === ref.providerID && m.modelID === ref.id)

    function save(patch) {
      state = { ...state, ...patch, updated: new Date().toISOString() }
      writeState(state)
    }

    async function switchTo(sessionID, providerID, modelID) {
      await ctx.session.switchModel({ sessionID, model: { providerID, id: modelID } })
    }

    // the model a chat will use for its next message
    async function currentModel(sessionID) {
      const info = await ctx.session.get({ sessionID })
      if (info && info.model) return info.model
      // a chat that never picked a model uses the configured default
      const def = await ctx.model.default(info && info.location ? { location: { directory: info.location.directory } } : undefined)
      const d = def && def.data
      return d ? { providerID: d.providerID, id: d.id } : undefined
    }

    const moves = new Map() // session -> times it was moved recently: never an endless switch / re-prompt loop
    async function moveOn(sessionID, reason, from) {
      if (switching.has(sessionID)) return
      const now = Date.now()
      const recent = (moves.get(sessionID) || []).filter((t) => now - t < 600_000)
      if (recent.length >= 4) {
        save({ lastEvent: `${reason}; stopped switching this chat (4 switches in 10 minutes)` })
        return
      }
      moves.set(sessionID, [...recent, now])
      switching.add(sessionID)
      try {
        const to = await pick(sessionID)
        if (!to) {
          save({ lastEvent: `${reason}; no free backup account is connected or all are used up` })
          return
        }
        if (from && from.providerID === "opencode" && !moved.has(sessionID)) {
          moved.set(sessionID, { providerID: from.providerID, id: from.id })
          await rememberMoved()
        }
        await switchTo(sessionID, to.providerID, to.modelID)
        save({ lastEvent: `${reason}; switched to ${to.name || to.modelID}`, using: to })
        const until = new Date(state.limitedUntil || Date.now()).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })
        const text =
          `[Automatic note from the course setup] ${reason}. ` +
          `Continuing with ${to.name || to.providerID + "/" + to.modelID}` +
          (to.own_limit ? ", another free OpenCode model "
            : to.shared ? " (a free service without an account, shared by everyone on this internet connection; it may keep what it is sent) "
            : " from your own free account ") +
          `(free, no payment). The built-in free models are tried again after ${until}. ` +
          `Never press "Subscribe": the course needs no payment. Please continue with my last request.`
        // "queue": delivered once the refused turn has ended, and it starts the next turn on the backup
        await ctx.session.prompt({ sessionID, text, delivery: "queue" })
      } catch (e) {
        save({ lastEvent: `switch failed: ${String(e && e.message ? e.message : e).slice(0, 200)}` })
      } finally {
        // only blocks a second move while this one runs: a backup that refuses right after the move must be able to
        // move the chat on again at once (OpenCode 2 retries a rate limit within seconds)
        switching.delete(sessionID)
      }
    }

    // a refused model call: OpenCode 2 does not retry a free-usage refusal; the retry hook still sees every failure
    await ctx.session.hook("retry", (event) => {
      const text = errorText(event.error)
      const model = event.model || {}
      const freeLimit = event.error && (event.error.type === "provider.free-limit" || FREE_LIMIT.test(text))
      const gone = !freeLimit && BACKUP_GONE.test(text)
      // a backup out of free requests (its own count, d-01bb85, or the student's account): mark it used up until
      // tomorrow and take the next one; the wait for the built-in models is not started again
      if (model.providerID && isBackup(model) && (freeLimit || gone || (BACKUP_LIMIT.test(text) && (event.attempt || 0) >= 2))) {
        event.decision = { retry: false }
        const now = Date.now()
        const used = fallbacks().find((m) => m.providerID === model.providerID && m.modelID === model.id) || {}
        // a shared keyless service (Kilo: 200 requests an hour per internet address) is tried again in an hour
        const until = used.shared && !gone ? Math.min(nextUtcMidnight(now), now + 3600_000) : nextUtcMidnight(now)
        save({ exhausted: { ...(state.exhausted || {}), [key(model.providerID, model.id)]: until } })
        setTimeout(() => moveOn(event.sessionID, gone ? `${used.name || model.id} is no longer offered, or not in your region`
          : `${used.name || model.id} has no free requests left ${used.shared ? "this hour" : "today"}`, model), 0)
        return
      }
      if (freeLimit) {
        event.decision = { retry: false }
        const now = Date.now()
        save({ limitedUntil: Math.min(nextUtcMidnight(now), now + RECHECK_MS), limitedSince: new Date(now).toISOString() })
        // after the hook returns: the refused turn must end before the chat can switch and continue
        setTimeout(() => moveOn(event.sessionID, "OpenCode's built-in free models are used up on this internet connection", model), 0)
        return
      }
    })

    // a new chat's title: OpenCode would ask the small model (a built-in free one) for it, one request of the shared
    // free count per chat (a two-message chat made 3 requests, 2 answers and 1 title: OpenCode 2.4.6, 2026-12-10,
    // d-1bdb4e), and while those are used up the request would only be refused. The title is always made from the first
    // words of the message instead.
    await ctx.session.hook("title", (event) => {
      if (!event.model || event.model.providerID !== "opencode") return
      const user = (event.messages || []).find((m) => m && m.role === "user")
      const content = user ? user.content : ""
      const text = typeof content === "string" ? content
        : Array.isArray(content) ? content.map((p) => (p && typeof p.text === "string" ? p.text : "")).join(" ") : ""
      const words = text.replace(/\s+/g, " ").trim().split(" ").slice(0, 6).join(" ")
      event.result = words ? words.slice(0, 60) : "New chat"
    })

    // every new message: while the built-in free models are used up, send it to the backup instead;
    // once they are likely available again, move a chat this add-on switched back to them
    await ctx.session.hook("prompt", async (event) => {
      const sessionID = event.sessionID
      if (switching.has(sessionID)) return
      try {
        const m = await currentModel(sessionID)
        if (!m) return
        const backup = isBackup(m)
        if (m.providerID === "opencode" && !backup && limited()) {
          const to = await pick(sessionID)
          if (!to) return
          if (!moved.has(sessionID)) {
            moved.set(sessionID, { providerID: m.providerID, id: m.id })
            await rememberMoved()
          }
          await switchTo(sessionID, to.providerID, to.modelID)
          save({ lastEvent: `new message sent to ${to.name || to.modelID} (built-in free models used up)`, using: to })
        } else if (backup && (exhausted(m.providerID, m.id) || (limited() && (await unlisted(sessionID, m))))) {
          const to = await pick(sessionID)
          if (to) await switchTo(sessionID, to.providerID, to.modelID)
        } else if ((m.providerID !== "opencode" || backup) && !limited() && moved.has(sessionID)) {
          const back = moved.get(sessionID)
          await switchTo(sessionID, back.providerID, back.id)
          moved.delete(sessionID) // only after the switch worked: otherwise the next message tries again
          await rememberMoved()
          save({ lastEvent: "built-in free models tried again" })
        }
      } catch (e) {
        save({ lastEvent: `switch failed: ${String(e && e.message ? e.message : e).slice(0, 200)}` })
      }
    })
  }
}
