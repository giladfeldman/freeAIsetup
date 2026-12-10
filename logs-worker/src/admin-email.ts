/**
 * Admin-email renderer: an exact copy of the shared reference renderer, STANDARD_VERSION 3 (synced 2026-12-10).
 * Pure functions, no dependencies. src/alerts.js wires KV storage and Amazon SES around it.
 * No local changes: everything this worker once patched (DigestInput.tables/.promptLines, headChars, dayMonth, utcDay,
 * the merged-entry explanation, the importance line in the plain-text digest) is now in the shared file. Do not edit
 * here; change the shared file and copy it again.
 */
import { createHash } from "node:crypto";

export const STANDARD_VERSION = 3;
export const SESSION_URL_CAP = 1900;

export type Priority = "P1" | "P2" | "P3" | "P4";
export const PRIORITY_LABEL: Record<Priority, string> = {
  P1: "CRITICAL", P2: "HIGH", P3: "MEDIUM", P4: "LOW",
};
/**
 * STANDARD §5 (v3, owner 2026-12-07: "once, then weekly"): an unchanged open issue is mailed once, then again only
 * after a week or when it got worse. 2 h slack so a daily cron a few seconds early still counts the 7th day.
 */
export const REPEAT_WINDOW_MS = 168 * 3600_000 - 2 * 3600_000;
const RANK: Record<Priority, number> = { P1: 1, P2: 2, P3: 3, P4: 4 };
export interface DueRow {
  priority: Priority;
  first_seen: number;
  last_seen: number;
  count: number;
  /** occurrences recorded since the last mail */
  count_since_alert: number;
  last_alerted_at: number | null;
  /** priority the issue had when it was last mailed; without it a raised priority cannot be seen */
  alerted_priority?: Priority | null;
}
const DAY_MS = 24 * 3600_000;
/** Occurrences since the mail before an issue can count as worse by rate (one or two more of a steady issue never do). */
export const WORSE_MIN_SINCE = 3;
/**
 * Worse since its last mail: its priority was raised, or it now happens at least twice as often as before the mail
 * (rates per day, each span floored at one day). A steady issue is NOT worse, whatever its count: a daily one is
 * mailed on days 1 and 8 (owner's "once, then weekly"; FreeAIGateway d-ab276e). A count-doubling rule was tried first
 * and mailed a steady daily issue on days 1, 2, 4 and 8 (caught by stream G, 2026-12-07).
 */
export function isWorse(r: DueRow, now: number): boolean {
  if (r.alerted_priority && RANK[r.priority] < RANK[r.alerted_priority]) return true;
  if (r.last_alerted_at === null || r.count_since_alert < WORSE_MIN_SINCE) return false;
  // A rate needs a history: with fewer than WORSE_MIN_SINCE occurrences before the mail (the usual case, since an
  // issue is mailed when first seen) the rate before is unknown, and a floored guess made every steady issue of 2+
  // a day "worse" on day 2 or 3 (review 2026-12-08). Then only a priority raise counts until the weekly mail.
  // A row whose since-count exceeds its total (a host that reset one but not the other) is not judged either.
  const before = r.count - r.count_since_alert;
  if (before < WORSE_MIN_SINCE) return false;
  const rateSince = r.count_since_alert / Math.max(now - r.last_alerted_at, DAY_MS);
  const rateBefore = before / Math.max(r.last_alerted_at - r.first_seen, DAY_MS);
  return rateSince >= 2 * rateBefore;
}
/** Due in today's mail: P1-P3, and never mailed, or seen again since its last mail and either a week old or worse. */
export function isDue(r: DueRow, now: number): boolean {
  if (r.priority === "P4") return false;
  if (r.last_alerted_at === null) return true;
  if (!(r.last_seen > r.last_alerted_at)) return false;
  return now - r.last_alerted_at >= REPEAT_WINDOW_MS || isWorse(r, now);
}

const COLOR: Record<Priority | "OK", string> = {
  P1: "#a32020", P2: "#c2410c", P3: "#a86400", P4: "#5a6570", OK: "#1f7a4d",
};
const FONT = "Segoe UI,Roboto,Helvetica,Arial,sans-serif";
const INK = "#1c1e21", SUB = "#5f6368", LINE = "#e3e5e8", PAGE = "#f4f5f7", CARD = "#ffffff";

export interface Importance {
  usersAffected?: string;   // "1", "all", "unknown"
  scienceAffected?: "yes" | "no" | "unknown";
  moneyAffected?: "yes" | "no" | "unknown";
  dataAtRisk?: "yes" | "no" | "unknown";
}

export interface AdminIssue {
  app: string;
  priority: Priority;
  summary: string;              // one line
  explanation: string;          // 2-3 plain sentences
  event: string;
  message?: string;
  errorClass?: string;
  route?: string;
  httpStatus?: number;
  requestId?: string;
  firstSeen: string;            // ISO
  lastSeen: string;             // ISO
  count: number;
  countSinceLastAlert?: number;
  fingerprint: string;
  environment: string;          // production | preview | local ...
  platform?: string;            // vercel | railway | render | local
  release?: string;
  userRef?: string;             // hashed id, never PII
  stack?: string;
  source?: string;              // "error log" | "user report" | "monitor"
  suggestedStep?: string;
  importance?: Importance;
  adminLogUrl?: string;
  platformLogUrl?: string;
}

export interface DigestInput {
  app: string;
  environment: string;
  periodStart: string;          // ISO
  periodEnd: string;            // ISO
  open: AdminIssue[];
  resolved: { summary: string; fingerprint: string; resolvedAt: string }[];
  noise: { event: string; count: number }[];
  numbers: { label: string; value: string | number }[];  // from the DB only
  alertingHealth: { label: string; value: string }[];
  adminUrl?: string;
  /** Optional extra sections after the headline numbers (e.g. usage tables); omitted = unchanged output. */
  tables?: { title: string; rows: [string, string][] }[];
  /** Optional extra lines for the whole-digest session prompt (e.g. how to pull the evidence); omitted = unchanged. */
  promptLines?: string[];
}

/** STANDARD section 7b: one group of findings in a monthly review. */
export interface ReviewGroup {
  issue: AdminIssue;
  facts: [string, string][];    // extra per-group lines (statuses, reasons, pointers)
  sessionLines?: string[];      // extra prompt lines (how to pull the evidence)
}

/** STANDARD section 7b: monthly findings review. Never sent with zero groups. */
export interface MonthlyReviewInput {
  app: string;
  environment: string;
  month: string;                // YYYY-MM
  source: string;               // what was reviewed, e.g. "the opt-in usage log"
  intro: string;                // plain 2-3 sentences: what these groups are and are not
  numbers: { label: string; value: string | number }[];
  groups: ReviewGroup[];
  note?: string;
  adminUrl?: string;
  wholeSessionLines?: string[];
}

// ---------------------------------------------------------------- helpers
// Admin mail and the session link must never carry a user's email address:
// error text often embeds one (a duplicate-key message, a failed send).
const EMAIL_RE = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g;
const ISSUE_TEXT_FIELDS = ["summary", "explanation", "message", "stack", "route", "suggestedStep"] as const;
export function redactEmails(s: string): string { return s.replace(EMAIL_RE, "[email]"); }
export function scrubIssue(i: AdminIssue): AdminIssue {
  const o: AdminIssue = { ...i };
  for (const k of ISSUE_TEXT_FIELDS) {
    const v = o[k];
    if (typeof v === "string") o[k] = redactEmails(v);
  }
  return o;
}
export function esc(s: unknown): string {
  return String(s ?? "")
    .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}

export function normaliseMessage(msg: string): string {
  return msg
    .replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi, "#")
    .replace(/\b[0-9a-f]{16,}\b/gi, "#")
    .replace(/\d+/g, "#")
    .trim()
    .slice(0, 200);
}

export function fingerprint(app: string, event: string, errorClass = "",
                            message = "", route = ""): string {
  return createHash("sha1")
    .update([app, event, errorClass, normaliseMessage(message), route].join("|"))
    .digest("hex").slice(0, 12);
}

/** Default classifier; hosts override per event. level: error|warn|fatal|info */
export function classify(level: string, opts: { userFacing?: boolean;
  countLastHour?: number; securityOrData?: boolean; down?: boolean } = {}): Priority {
  if (opts.down || opts.securityOrData || level === "fatal") return "P1";
  if (level === "error" && (opts.countLastHour ?? 0) >= 5) return "P2";
  if (level === "error" && opts.userFacing) return "P2";
  if (level === "error") return "P3";
  return "P4";
}

/** Throttle decision (STANDARD §5). lastAlertedAt null = never alerted. */
/** v2 24 h throttle, kept for hosts not yet on v3; new code uses isDue. */
export function shouldAlert(p: Priority, lastAlertedAt: Date | null,
                            alertsToday: number, now = new Date()): boolean {
  if (p === "P4") return false;
  if (alertsToday >= 10) return false;
  if (!lastAlertedAt) return true;
  return now.getTime() - lastAlertedAt.getTime() >= 24 * 3600 * 1000;
}

/** Environment label from the platform marker, never NODE_ENV (STANDARD §6). */
export function environmentLabel(env: Record<string, string | undefined> = process.env): string {
  if (env.VERCEL_ENV) return env.VERCEL_ENV;
  if (env.RAILWAY_ENVIRONMENT_NAME) return env.RAILWAY_ENVIRONMENT_NAME;
  // Legacy: the R worker ran on Render until 2026-11-18. Kept so a Render fallback
  // deploy still labels itself; harmless on Railway (checked above).
  if (env.RENDER) return env.IS_PULL_REQUEST === "true" ? "preview" : "production";
  return "local";
}

export function emailPolicy(environment: string,
  env: Record<string, string | undefined> = process.env): { send: boolean; prefix: string } {
  if (environment === "production") return { send: true, prefix: "" };
  if (env.ALERT_EMAILS_NON_PRODUCTION === "1") {
    const tag = environment === "local" ? "LOCAL TEST" : environment.toUpperCase();
    return { send: true, prefix: `[${tag} - NOT PRODUCTION] ` };
  }
  return { send: false, prefix: "" };
}

// Fixed English month names: toLocaleDateString's "short" month follows the runtime's ICU data
// (Node 26 prints "Sept"), so the TS and Python twins would disagree. Never use it in a subject.
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
/** "15 Sep": the day and month in Europe/Vienna (the owner's time zone), fixed English month name. */
export function dayMonth(iso: string): string {
  const parts = new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Vienna", day: "numeric", month: "numeric" }).formatToParts(new Date(iso));
  const get = (t: string) => Number(parts.find((p) => p.type === t)?.value);
  return `${get("day")} ${MONTHS[get("month") - 1]}`;
}
/** First n characters by code point, so a cut never leaves a lone surrogate (encodeURIComponent throws on one). */
/** The UTC calendar day of a timestamp ("2026-11-30"), for prompts that name whole days; non-dates pass through. */
export function utcDay(iso: string): string {
  const t = Date.parse(iso);
  return Number.isFinite(t) ? new Date(t).toISOString().slice(0, 10) : iso;
}
export function headChars(s: string, n: number): string { return Array.from(s).slice(0, n).join(""); }

export function sessionPrompt(i: AdminIssue): string {
  i = scrubIssue(i);
  const stackTop = (i.stack ?? "").split("\n").map((l) => l.trim()).filter(Boolean)
    .slice(0, 3).join(" / ");
  const origin = i.environment === "production" ? "Production issue"
    : `${i.environment === "local" ? "LOCAL TEST" : i.environment.toUpperCase()} issue (NOT production)`;
  return [
    `${origin} from ${i.app} (${i.priority} ${PRIORITY_LABEL[i.priority]}), alerted ${new Date().toISOString()}.`,
    `Summary: ${i.summary}`,
    `Event: ${i.event} | Fingerprint: ${i.fingerprint} | Count: ${i.count} since ${i.firstSeen} | Release: ${i.release ?? "not recorded"}`,
    `Error: ${headChars(i.message ?? "not recorded", 300)}`,
    `Stack top: ${stackTop || "not recorded"}`,
    `Admin log: ${i.adminLogUrl ?? "not recorded"}`,
    "Investigate per the never-guess rule: reproduce locally first (never debug against production),",
    "find the root cause, fix it with a test, then /release. If it is not a real issue, say why and log it.",
  ].join("\n");
}

export function sessionUrl(prompt: string, folder = process.env.ADMIN_EMAIL_SESSION_FOLDER): string {
  const tail = folder ? `&folder=${encodeURIComponent(folder)}` : "";
  const build = (t: string) => `claude://code/new?q=${encodeURIComponent(t)}${tail}`;
  if (build(prompt).length <= SESSION_URL_CAP) return build(prompt);
  const note = "\n[... cut to fit the link; open the admin log for the rest]";
  // Keep the Admin log line: it is how the session fetches the rest.
  const lines = prompt.split("\n");
  const logLine = lines.find((l) => l.startsWith("Admin log:")) ?? "";
  const body = lines.filter((l) => l !== logLine);
  let log = logLine;
  const join = () => [...body, log].filter(Boolean).join("\n") + note;
  // Cut by code points so a cut never leaves a lone surrogate (encodeURIComponent throws on one).
  const cut = (s: string) => Array.from(s).slice(0, -20).join("");
  while (body.length > 1 && build(join()).length > SESSION_URL_CAP) body.pop();
  while (body.length && body[body.length - 1] && build(join()).length > SESSION_URL_CAP) {
    body[body.length - 1] = cut(body[body.length - 1] ?? "");
  }
  // Only when the admin-log line alone is too long: cut it too (it can never loop forever).
  while (log && build(join()).length > SESSION_URL_CAP) log = cut(log);
  return build(join());
}

// ---------------------------------------------------------------- HTML parts
function button(url: string, label: string, primary = false): string {
  const [bg, fg, bd] = primary ? ["#0b57d0", "#ffffff", "#0b57d0"] : ["#ffffff", "#0b57d0", "#9db5e3"];
  return `<table role="presentation" cellpadding="0" cellspacing="0" align="left" style="margin:8px 8px 0 0;"><tr><td bgcolor="${bg}" style="background:${bg};border:1px solid ${bd};border-radius:6px;padding:7px 14px;"><a href="${esc(url)}" style="color:${fg};font-family:${FONT};font-size:13px;font-weight:600;text-decoration:none;white-space:nowrap;">${esc(label)}</a></td></tr></table>`;
}
const clear = '<div style="clear:both;font-size:1px;line-height:1px;">&nbsp;</div>';

function rows(pairs: [string, unknown][]): string {
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="width:100%;font-size:13.5px;">` +
    pairs.map(([k, v]) => `<tr><td class="muted" style="padding:5px 10px 5px 0;color:${SUB};width:150px;vertical-align:top;border-bottom:1px solid #f0f1f3;">${esc(k)}</td><td class="ink" style="padding:5px 0;color:${INK};vertical-align:top;border-bottom:1px solid #f0f1f3;word-break:break-word;">${v === undefined || v === null || v === "" ? '<span style="color:#9aa0a6;">not recorded</span>' : esc(v)}</td></tr>`).join("") +
    "</table>";
}

function section(heading: string, body: string): string {
  if (!body) return "";
  return `<tr><td class="card" bgcolor="${CARD}" style="background:${CARD};border:1px solid ${LINE};border-radius:10px;padding:16px 20px;"><div class="sub" style="font-size:12.5px;font-weight:700;letter-spacing:.06em;text-transform:uppercase;color:${SUB};margin-bottom:8px;">${esc(heading)}</div>${body}</td></tr><tr><td style="height:12px;font-size:1px;line-height:1px;">&nbsp;</td></tr>`;
}

function page(title: string, bandColor: string, head: string, sub: string,
              sections: string, footer: string, banner = ""): string {
  const css = "body{margin:0;padding:0;}table{border-collapse:collapse;}a{text-decoration:none;}" +
    "code,pre{font-family:Consolas,Monaco,monospace;font-size:12px;}" +
    "@media (prefers-color-scheme: dark){.page{background:#1b1c1e !important;}" +
    ".card{background:#242629 !important;border-color:#3a3d41 !important;}" +
    ".ink{color:#e8eaed !important;}.muted,.sub{color:#a8acb1 !important;}" +
    ".pre{background:#2c3138 !important;color:#e8eaed !important;}}";
  return `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark"><title>${esc(title)}</title><style>${css}</style></head><body style="margin:0;padding:0;"><table role="presentation" class="page" width="100%" cellpadding="0" cellspacing="0" bgcolor="${PAGE}" style="width:100%;background:${PAGE};"><tr><td align="center" style="padding:16px 8px;"><table role="presentation" width="720" cellpadding="0" cellspacing="0" style="width:100%;max-width:720px;font-family:${FONT};font-size:15px;line-height:1.5;color:${INK};">` +
    (banner ? `<tr><td bgcolor="#fff4ce" style="background:#fff4ce;color:#5c4400;padding:10px 16px;border-radius:8px;font-size:13.5px;font-weight:600;">${esc(banner)}</td></tr><tr><td style="height:10px;font-size:1px;">&nbsp;</td></tr>` : "") +
    `<tr><td bgcolor="${bandColor}" style="background:${bandColor};padding:16px 20px;border-radius:10px;color:#ffffff;"><div style="font-size:20px;font-weight:700;color:#ffffff;">${esc(head)}</div><div style="font-size:14px;color:#ffffff;margin-top:4px;">${esc(sub)}</div></td></tr><tr><td style="height:12px;font-size:1px;line-height:1px;">&nbsp;</td></tr>` +
    sections +
    `<tr><td class="muted" align="center" style="color:${SUB};font-size:11.5px;padding:6px 0 18px 0;">${footer}</td></tr></table></td></tr></table></body></html>`;
}

function importanceLine(im: Importance = {}): string {
  return `Users affected: ${im.usersAffected ?? "unknown"} · Science output affected: ${im.scienceAffected ?? "unknown"} · Money/cost affected: ${im.moneyAffected ?? "unknown"} · Data at risk: ${im.dataAtRisk ?? "unknown"}`;
}

export function subjectFor(i: AdminIssue, prefix = ""): string {
  return `${prefix}[${i.priority} ${PRIORITY_LABEL[i.priority]}] ${i.app} · ${i.summary}`.slice(0, 180);
}

export function renderIssueAlert(i: AdminIssue, opts: { prefix?: string; folder?: string } = {}):
  { subject: string; html: string; text: string } {
  i = scrubIssue(i);
  const prefix = opts.prefix ?? "";
  const url = sessionUrl(sessionPrompt(i), opts.folder ?? process.env.ADMIN_EMAIL_SESSION_FOLDER);
  const label = PRIORITY_LABEL[i.priority];
  const banner = prefix ? `${prefix.trim()} — no production user was affected by this event.` : "";
  const details: [string, unknown][] = [
    ["Event", i.event], ["Message", i.message], ["Error class", i.errorClass],
    ["Route / job", i.route], ["HTTP status", i.httpStatus], ["Request id", i.requestId],
    ["First seen", i.firstSeen], ["Last seen", i.lastSeen],
    ["Occurrences", i.countSinceLastAlert != null ? `${i.count} (${i.countSinceLastAlert} since last alert)` : i.count],
    ["Fingerprint", i.fingerprint], ["Environment", `${i.environment}${i.platform ? " · " + i.platform : ""}`],
    ["Release", i.release], ["User (hashed)", i.userRef], ["Source", i.source ?? "error log"],
  ];
  const stack = i.stack
    ? `<div class="pre" style="margin-top:10px;background:#f6f8fa;border:1px solid ${LINE};border-radius:6px;padding:10px;white-space:pre-wrap;font-family:Consolas,Monaco,monospace;font-size:12px;color:${INK};">${esc(i.stack.split("\n").slice(0, 12).join("\n"))}</div>`
    : `<div class="muted" style="margin-top:8px;color:${SUB};font-size:12.5px;">Stack trace: not recorded</div>`;
  const btns = button(url, "Start a Claude Code session on this issue", true) +
    (i.adminLogUrl ? button(i.adminLogUrl, "Open admin log") : "") +
    (i.platformLogUrl ? button(i.platformLogUrl, "Open platform logs") : "") + clear;
  const sections =
    section("What happened", `<div class="ink" style="color:${INK};">${esc(i.explanation)}</div>`) +
    section("Priority and importance", `<div class="ink" style="color:${COLOR[i.priority]};font-weight:700;">${i.priority} ${label}</div><div class="ink" style="color:${INK};font-size:13.5px;margin-top:4px;">${esc(importanceLine(i.importance))}</div>`) +
    section("Suggested first step", `<div class="ink" style="color:${INK};">${esc(i.suggestedStep ?? "Open the session below; it will reproduce the error locally first.")}</div>${btns}`) +
    section("Error details", rows(details) + stack);
  const footer = `${esc(i.app)} · ${esc(i.environment)} · admin email standard v${STANDARD_VERSION}<br>${i.priority} alert. An unchanged issue is mailed again after 7 days, or sooner if it gets worse; further occurrences are counted and appear in the next mail or the fortnight digest.${(opts.folder ?? process.env.ADMIN_EMAIL_SESSION_FOLDER) ? "" : "<br>ADMIN_EMAIL_SESSION_FOLDER is not set, so the session button opens without a project folder."}`;
  const html = page(subjectFor(i, prefix), COLOR[i.priority], `${i.priority} ${label} · ${i.app}`, i.summary, sections, footer, banner);
  const text = [
    banner, subjectFor(i, prefix), "", "WHAT HAPPENED", i.explanation, "",
    "PRIORITY AND IMPORTANCE", `${i.priority} ${label}`, importanceLine(i.importance), "",
    "SUGGESTED FIRST STEP", i.suggestedStep ?? "Open the session link below.", "",
    "ERROR DETAILS", ...details.map(([k, v]) => `${k}: ${v ?? "not recorded"}`),
    "", "Stack:", (i.stack ?? "not recorded").split("\n").slice(0, 12).join("\n"), "",
    `Start a Claude Code session: ${url}`, i.adminLogUrl ? `Admin log: ${i.adminLogUrl}` : "",
  ].filter((l) => l !== undefined).join("\n");
  return { subject: subjectFor(i, prefix), html, text };
}

/**
 * Error text on each fortnight-digest card (added in Meta Science Arena 2026-12-02, d-bbd409; moved into the shared renderer 2026-12-05, d-106da6).
 * The shared renderer's card shows summary, counts and fingerprint only, so a digest issue whose
 * summary is a generic line ("could not save human response") reached the owner with no error at
 * all. Standard §3 asks every admin mail to state all it knows about the error; until the shared
 * renderer carries this (debt logged), this line does: error class, message + redacted detail
 * (first 400 chars), where it happened and the release.
 */
export function digestErrorLine(i: AdminIssue): string {
  const err = (i.message ?? "").replace(/\s+/g, " ").trim();
  const head = err.length > 400 ? `${err.slice(0, 399)}…` : err;
  return `Error: ${i.errorClass ? `${i.errorClass}: ` : ""}${head || "not recorded"} · where: ${i.environment}${i.release ? ` @ ${i.release}` : ""}`;
}

export function renderDigest(d: DigestInput, opts: { prefix?: string; folder?: string } = {}):
  { subject: string; html: string; text: string } {
  const prefix = opts.prefix ?? "";
  const folder = opts.folder ?? process.env.ADMIN_EMAIL_SESSION_FOLDER;
  const order: Priority[] = ["P1", "P2", "P3", "P4"];
  d = { ...d, open: d.open.map(scrubIssue), resolved: d.resolved.map((r) => ({ ...r, summary: redactEmails(r.summary || "(no summary recorded)") })) };
  const open = [...d.open].sort((a, b) => order.indexOf(a.priority) - order.indexOf(b.priority));
  const p1 = open.filter((i) => i.priority === "P1").length;
  const p2 = open.filter((i) => i.priority === "P2").length;
  const worst = open[0]?.priority;
  const verdict = !open.length ? "all quiet" : (p1 || p2) ? "action required" : "needs attention";
  const fmt = dayMonth;
  const subject = `${prefix}[${d.app}] Fortnight digest ${fmt(d.periodStart)}–${fmt(d.periodEnd)}: ${open.length} open issue${open.length === 1 ? "" : "s"} (${p1} P1, ${p2} P2) · ${verdict}`;
  const cards = open.map((i) => `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="width:100%;margin:0 0 10px 0;border:1px solid ${LINE};"><tr><td width="5" bgcolor="${COLOR[i.priority]}" style="background:${COLOR[i.priority]};width:5px;padding:0;font-size:1px;">&nbsp;</td><td class="card" bgcolor="${CARD}" style="background:${CARD};padding:10px 14px;"><span style="color:${COLOR[i.priority]};font-weight:700;font-size:12px;">${i.priority} ${PRIORITY_LABEL[i.priority]}</span><div class="ink" style="color:${INK};font-size:14.5px;">${esc(i.summary)}</div><div class="muted" style="color:${SUB};font-size:12.5px;">${esc(i.event)} · ${i.count}× · first ${esc(i.firstSeen)} · last ${esc(i.lastSeen)} · ${esc(i.fingerprint)}</div><div class="muted" style="color:${SUB};font-size:12.5px;font-family:Consolas,Menlo,monospace;word-break:break-word;">${esc(digestErrorLine(i))}</div>${button(sessionUrl(sessionPrompt(i), folder), "Start a session on this issue", true)}${clear}</td></tr></table>`).join("");
  const wholePrompt = `Fortnight admin digest for ${d.app}, ${utcDay(d.periodStart)} to ${utcDay(d.periodEnd)}: ${open.length} open issues (${p1} P1, ${p2} P2).\n` +
    (d.promptLines?.length ? d.promptLines.join("\n") + "\n" : "") +
    open.slice(0, 15).map((i) => `- ${i.priority} ${i.summary} [${i.fingerprint}] ${i.count}x`).join("\n") +
    `\nAdmin: ${d.adminUrl ?? "not recorded"}\nTriage these per the never-guess rule; reproduce locally, fix or log each to TODO.md with debt.py.`;
  const nums = d.numbers.map((n) => `<table role="presentation" cellpadding="0" cellspacing="0" align="left" style="margin:0 24px 10px 0;"><tr><td><div class="muted" style="font-size:11px;text-transform:uppercase;letter-spacing:.05em;color:${SUB};">${esc(n.label)}</div><div class="ink" style="font-size:22px;font-weight:600;color:${INK};">${esc(n.value)}</div></td></tr></table>`).join("") + clear;
  const sections =
    section("Headline numbers", nums) +
    (d.tables ?? []).map((t) => section(t.title, t.rows.length ? rows(t.rows) : `<div class="muted" style="color:${SUB};">none</div>`)).join("") +
    section(`Still open (${open.length})`, cards || `<div class="ink" style="color:${COLOR.OK};">No open issues. The alerting is alive — this digest is its proof.</div>`) +
    section(`Resolved this fortnight (${d.resolved.length})`, d.resolved.length ? `<ul style="margin:0;padding-left:18px;">${d.resolved.map((r) => `<li class="ink" style="color:${INK};">${esc(r.summary)} <span class="muted" style="color:${SUB};font-size:12px;">${esc(r.fingerprint)} · ${esc(r.resolvedAt)}</span></li>`).join("")}</ul>` : "") +
    section("Low-priority noise (P4)", d.noise.length ? rows(d.noise.slice(0, 15).map((n) => [n.event, `${n.count}×`])) : "") +
    section("Health of the alerting itself", rows(d.alertingHealth.map((h) => [h.label, h.value]))) +
    section("Act on this digest", button(sessionUrl(wholePrompt, folder), "Start a session on this whole digest", true) + (d.adminUrl ? button(d.adminUrl, "Open admin") : "") + clear);
  const band = worst ? COLOR[worst] : COLOR.OK;
  const html = page(subject, band, `${d.app} · fortnight digest`, `${fmt(d.periodStart)}–${fmt(d.periodEnd)} · ${verdict}`, sections,
    `${esc(d.app)} · ${esc(d.environment)} · admin email standard v${STANDARD_VERSION}<br>Sent on the 1st and 15th of each month. Other days, issues arrive together in at most one mail a day; this digest lists every open issue.`,
    prefix ? `${prefix.trim()} — not a production digest.` : "");
  const text = [subject, "", "HEADLINE NUMBERS", ...d.numbers.map((n) => `${n.label}: ${n.value}`), "",
    ...(d.tables ?? []).flatMap((t) => [t.title.toUpperCase(), ...(t.rows.length ? t.rows.map(([k, v]) => `${k}: ${v}`) : ["none"]), ""]),
    `STILL OPEN (${open.length})`, ...open.flatMap((i) => [`${i.priority} ${PRIORITY_LABEL[i.priority]} ${i.summary} [${i.fingerprint}] ${i.count}x`, `  ${digestErrorLine(i)}`]),
    "", `RESOLVED (${d.resolved.length})`, ...d.resolved.map((r) => `${r.summary} [${r.fingerprint}]`),
    "", "LOW-PRIORITY NOISE", ...d.noise.slice(0, 15).map((n) => `${n.event}: ${n.count}x`),
    "", "ALERTING HEALTH", ...d.alertingHealth.map((h) => `${h.label}: ${h.value}`),
    "", `Start a session on this digest: ${sessionUrl(wholePrompt, folder)}`].join("\n");
  return { subject, html, text };
}

/** Session prompt for one monthly-review group. Evidence lines come first so sessionUrl's
 *  trimming (from the end) drops the pointer lines before the evidence. */
export function reviewGroupPrompt(r: ReviewGroup, month: string, environment: string): string {
  // Scrub here too (as the Python twin does): this function is exported and may be called on its own.
  const i = scrubIssue(r.issue);
  r = { ...r, facts: r.facts.map(([k, v]) => [k, redactEmails(String(v))] as [string, string]) };
  const origin = environment === "production" ? "Monthly review finding" : `${environment === "local" ? "LOCAL TEST" : environment.toUpperCase()} monthly review finding (NOT production)`;
  return [
    `${origin} from ${i.app} (${i.priority} ${PRIORITY_LABEL[i.priority]}), month ${month}.`,
    `Summary: ${i.summary}`,
    `Event: ${i.event} | Fingerprint: ${i.fingerprint} | Count: ${i.count} from ${i.firstSeen} to ${i.lastSeen} | Release: ${i.release ?? "not recorded"}`,
    `Detail: ${headChars(i.message ?? "not recorded", 300)}`,
    "This is a candidate, not a confirmed defect. Decide per the never-guess rule: reproduce locally first (never debug against production);",
    "if the app is wrong, fix the class with regression tests, then /release; if the source is right to be flagged, say why. Log anything unfixed with debt.py.",
    ...(r.sessionLines ?? []),
    ...r.facts.map(([k, v]) => `${k}: ${v}`),
    `Admin log: ${i.adminLogUrl ?? "not recorded"}`,
  ].join("\n");
}

export function renderMonthlyReview(d: MonthlyReviewInput, opts: { prefix?: string; folder?: string } = {}):
  { subject: string; html: string; text: string } {
  const prefix = opts.prefix ?? "";
  const folder = opts.folder ?? process.env.ADMIN_EMAIL_SESSION_FOLDER;
  const order: Priority[] = ["P1", "P2", "P3", "P4"];
  // Section 7b: a month with no findings sends nothing, so an empty review is a caller bug, never a quiet email.
  if (!d.groups?.length) throw new Error("renderMonthlyReview: zero groups (section 7b sends nothing for a month with no findings)");
  const mm = /^(\d{4})-(\d{2})$/.exec(d.month);
  if (!mm || +mm[2] < 1 || +mm[2] > 12) throw new Error(`renderMonthlyReview: month must be YYYY-MM, got ${JSON.stringify(d.month)}`);
  const groups = d.groups.map((g) => ({ ...g, issue: scrubIssue(g.issue), facts: g.facts.map(([k, v]) => [k, redactEmails(v)] as [string, string]) })).sort((a, b) => order.indexOf(a.issue.priority) - order.indexOf(b.issue.priority));
  const p1 = groups.filter((g) => g.issue.priority === "P1").length;
  const p2 = groups.filter((g) => g.issue.priority === "P2").length;
  const verdict = (p1 || p2) ? "action required" : "needs attention";
  const monthLabel = `${MONTHS[+mm[2] - 1]} ${mm[1]}`;
  const subject = `${prefix}[${d.app}] Monthly review ${monthLabel}: ${groups.length} issue group${groups.length === 1 ? "" : "s"} (${p1} P1, ${p2} P2) · ${verdict}`;
  const urls = groups.map((g) => sessionUrl(reviewGroupPrompt(g, d.month, d.environment), folder));
  const cards = groups.map((g, idx) => {
    const i = g.issue;
    return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="width:100%;margin:0 0 10px 0;border:1px solid ${LINE};"><tr><td width="5" bgcolor="${COLOR[i.priority]}" style="background:${COLOR[i.priority]};width:5px;padding:0;font-size:1px;">&nbsp;</td><td class="card" bgcolor="${CARD}" style="background:${CARD};padding:10px 14px;"><span style="color:${COLOR[i.priority]};font-weight:700;font-size:12px;">${i.priority} ${PRIORITY_LABEL[i.priority]}</span><div class="ink" style="color:${INK};font-size:14.5px;">${esc(i.summary)}</div><div class="ink" style="color:${INK};font-size:13px;margin:4px 0;">${esc(i.explanation ?? "")}</div>` +
      rows([["Rows", `${i.count} · first ${i.firstSeen} · last ${i.lastSeen}`], ...g.facts, ["Fingerprint", i.fingerprint], ["Suggested first step", i.suggestedStep ?? ""]]) +
      `${button(urls[idx], "Start a Claude Code session on this group", true)}${clear}</td></tr></table>`;
  }).join("");
  const wholePrompt = [
    `Monthly review of ${d.source} for ${d.app}, ${d.month}: ${groups.length} issue groups (${p1} P1, ${p2} P2).`,
    "Triage each group per the never-guess rule: reproduce locally, fix the class or log it to TODO.md with debt.py.",
    ...(d.wholeSessionLines ?? []),
    ...groups.slice(0, 15).map((g) => `- ${g.issue.priority} ${g.issue.summary} [${g.issue.fingerprint}] ${g.issue.count}x`),
    `Admin: ${d.adminUrl ?? "not recorded"}`,
  ].join("\n");
  const nums = d.numbers.map((n) => `<table role="presentation" cellpadding="0" cellspacing="0" align="left" style="margin:0 24px 10px 0;"><tr><td><div class="muted" style="font-size:11px;text-transform:uppercase;letter-spacing:.05em;color:${SUB};">${esc(n.label)}</div><div class="ink" style="font-size:22px;font-weight:600;color:${INK};">${esc(n.value)}</div></td></tr></table>`).join("") + clear;
  const sections =
    section("What this is", `<div class="ink" style="color:${INK};">${esc(d.intro)}</div>`) +
    section("Headline numbers", nums) +
    section(`Issue groups (${groups.length})`, cards) +
    section("Act on this review", button(sessionUrl(wholePrompt, folder), "Start a session on this whole review", true) + (d.adminUrl ? button(d.adminUrl, "Open admin log") : "") + clear +
      (d.note ? `<div class="muted" style="color:${SUB};font-size:12.5px;margin-top:8px;">${esc(d.note)}</div>` : ""));
  const band = groups[0] ? COLOR[groups[0].issue.priority] : COLOR.OK;
  const html = page(subject, band, `${d.app} · monthly review`, `${monthLabel} · ${d.source} · ${verdict}`, sections,
    `${esc(d.app)} · ${esc(d.environment)} · admin email standard v${STANDARD_VERSION}<br>Sent on the 1st of each month, only when the month has findings. Issue alerts and the fortnight digest are unchanged.${folder ? "" : "<br>ADMIN_EMAIL_SESSION_FOLDER is not set, so the session buttons open without a project folder."}`,
    prefix ? `${prefix.trim()} — not a production review.` : "");
  const text = [prefix ? `${prefix.trim()} — not a production review.` : "", subject, "", "WHAT THIS IS", d.intro, "",
    "HEADLINE NUMBERS", ...d.numbers.map((n) => `${n.label}: ${n.value}`), "",
    `ISSUE GROUPS (${groups.length})`,
    ...groups.flatMap((g, idx) => [
      `${g.issue.priority} ${PRIORITY_LABEL[g.issue.priority]} ${g.issue.summary} [${g.issue.fingerprint}] ${g.issue.count}x`,
      `  ${g.issue.explanation ?? ""}`,
      ...g.facts.map(([k, v]) => `  ${k}: ${v}`),
      `  Suggested first step: ${g.issue.suggestedStep ?? "not recorded"}`,
      `  Start a session on this group: ${urls[idx]}`, ""]),
    d.note ?? "", "", `Start a session on this whole review: ${sessionUrl(wholePrompt, folder)}`,
    d.adminUrl ? `Admin log: ${d.adminUrl}` : ""].join("\n");
  return { subject, html, text };
}

// ---------------------------------------------------------------- one daily issue mail
/**
 * ONE mail listing every issue waiting to be reported (owner, 2026-11-29: "only one email
 * digest of all issues together. no more than once a day."). Replaces one mail per issue.
 * Issues with the same summary are shown once, with their counts added (one failed board
 * writes two failure records; they are one problem to the reader).
 */
export function groupIssuesBySummary(issues: AdminIssue[]): AdminIssue[] {
  const order: Priority[] = ["P1", "P2", "P3", "P4"];
  const by = new Map<string, AdminIssue>();
  const records = new Map<string, number>();   // how many records were merged into each entry
  for (const i of issues) {
    const prev = by.get(i.summary);
    records.set(i.summary, (records.get(i.summary) ?? 0) + 1);
    if (!prev) { by.set(i.summary, { ...i }); continue; }
    const worst = order.indexOf(i.priority) < order.indexOf(prev.priority) ? i : prev;
    by.set(i.summary, {
      ...worst,
      count: prev.count + i.count,
      countSinceLastAlert: (prev.countSinceLastAlert ?? 0) + (i.countSinceLastAlert ?? 0) || undefined,
      firstSeen: prev.firstSeen < i.firstSeen ? prev.firstSeen : i.firstSeen,
      lastSeen: prev.lastSeen > i.lastSeen ? prev.lastSeen : i.lastSeen,
      message: [prev.message, i.message].filter(Boolean).join(" | ").slice(0, 600),
    });
  }
  // The kept explanation is one record's own (it may carry that record's count); a merged entry says so, with the total.
  for (const [summary, n] of records) {
    const g = by.get(summary)!;
    if (n > 1) g.explanation = `${(g.explanation ?? "").trim()} (Merged: ${g.count} reports in ${n} records with the same summary; counts are added, the explanation above is from one record.)`;
  }
  return [...by.values()].sort((a, b) => order.indexOf(a.priority) - order.indexOf(b.priority));
}

export function renderIssueDigest(app: string, environment: string, issuesIn: AdminIssue[],
  opts: { prefix?: string; folder?: string; adminUrl?: string } = {}):
  { subject: string; html: string; text: string } {
  const prefix = opts.prefix ?? "";
  const folder = opts.folder ?? process.env.ADMIN_EMAIL_SESSION_FOLDER;
  // Never a "0 issues" mail (STANDARD §1: never sent when no issue is due); same rule as renderMonthlyReview.
  if (!issuesIn.length) throw new Error("renderIssueDigest: no issues - nothing is due, send nothing");
  // Redact email addresses like every sibling renderer (consult 2026-11-30: this one alone did not).
  const issues = groupIssuesBySummary(issuesIn.map(scrubIssue));
  const n = (p: Priority) => issues.filter((i) => i.priority === p).length;
  const worst = issues[0].priority;
  const counts = (["P1", "P2", "P3", "P4"] as Priority[]).filter((p) => n(p)).map((p) => `${n(p)} ${p}`).join(", ");
  const subject = `${prefix}[${worst} ${PRIORITY_LABEL[worst]}] ${app} · ${issues.length} issue${issues.length === 1 ? "" : "s"} today (${counts})`.slice(0, 180);
  const cards = issues.map((i) => {
    const seen = `${i.count}× since ${i.firstSeen.slice(0, 10)}, last ${i.lastSeen.slice(0, 16).replace("T", " ")} UTC`;
    return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="width:100%;margin:0 0 10px 0;border:1px solid ${LINE};"><tr><td width="5" bgcolor="${COLOR[i.priority]}" style="background:${COLOR[i.priority]};width:5px;padding:0;font-size:1px;">&nbsp;</td><td class="card" bgcolor="${CARD}" style="background:${CARD};padding:10px 14px;">` +
      `<span style="color:${COLOR[i.priority]};font-weight:700;font-size:12px;">${i.priority} ${PRIORITY_LABEL[i.priority]}</span>` +
      `<div class="ink" style="color:${INK};font-size:15px;font-weight:600;">${esc(i.summary)}</div>` +
      `<div class="ink" style="color:${INK};font-size:13.5px;margin-top:4px;">${esc(i.explanation)}</div>` +
      (i.suggestedStep ? `<div class="ink" style="color:${INK};font-size:13.5px;margin-top:4px;"><b>First step:</b> ${esc(i.suggestedStep)}</div>` : "") +
      `<div class="muted" style="color:${SUB};font-size:12px;margin-top:4px;font-family:Consolas,Menlo,monospace;word-break:break-word;">${esc(digestErrorLine(i))}</div>` +
      `<div class="muted" style="color:${SUB};font-size:12px;margin-top:4px;">${esc(importanceLine(i.importance))}<br>${esc(seen)} · ${esc(i.event)} · ${esc(i.fingerprint)}</div>` +
      button(sessionUrl(sessionPrompt(i), folder), "Start a session on this issue", true) +
      (i.adminLogUrl ? button(i.adminLogUrl, "Open admin log") : "") + clear +
      `</td></tr></table>`;
  }).join("");
  const wholePrompt = `Daily issue mail for ${app}: ${issues.length} issues (${counts}).\n` +
    issues.slice(0, 15).map((i) => `- ${i.priority} ${i.summary} [${i.fingerprint}] ${i.count}x`).join("\n") +
    `\nAdmin: ${opts.adminUrl ?? "not recorded"}\nInvestigate per the never-guess rule: reproduce locally first, fix each with a test or log it to TODO.md with debt.py.`;
  const sections =
    section(`Issues (${issues.length})`, cards) +
    section("Act on all of them", button(sessionUrl(wholePrompt, folder), "Start one session on all of these", true) + (opts.adminUrl ? button(opts.adminUrl, "Open admin") : "") + clear);
  const footer = `${esc(app)} · ${esc(environment)} · admin email standard v${STANDARD_VERSION}<br>At most one mail like this a day, listing every issue seen since the last one. An unchanged issue is mailed again after 7 days, or sooner if it gets worse.`;
  const html = page(subject, COLOR[worst], `${app} · ${issues.length} issue${issues.length === 1 ? "" : "s"}`, counts, sections, footer,
    prefix ? `${prefix.trim()} — not a production mail.` : "");
  const text = [subject, "",
    ...issues.flatMap((i) => [`${i.priority} ${PRIORITY_LABEL[i.priority]}: ${i.summary}`, i.explanation,
      i.suggestedStep ? `First step: ${i.suggestedStep}` : "", digestErrorLine(i), importanceLine(i.importance), `${i.count}x since ${i.firstSeen} [${i.fingerprint}]`,
      `Session: ${sessionUrl(sessionPrompt(i), folder)}`, ""]),
    `Start one session on all of these: ${sessionUrl(wholePrompt, folder)}`].filter((l) => l !== undefined).join("\n");
  return { subject, html, text };
}
