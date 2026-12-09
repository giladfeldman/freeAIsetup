"""Tests for the Codespace start page (.devcontainer/startpage/server.py), with no real OpenRouter or OpenCode.

  python tests/startpage/test_startpage.py
Each check prints PASS/FAIL; exit code 1 if any failed.
"""
import base64
import importlib.util
import json
import os
import pathlib
import sys
import tempfile
import threading
import urllib.error
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[2]
TMP = pathlib.Path(tempfile.mkdtemp())
os.environ.update(MS_STARTPAGE_PORT="18600", METASCIENCE_DIR="/workspaces/MetaScience",
                  MS_FREE_AI_STATE=str(TMP / "state.json"), MS_FREE_AI_FALLBACK=str(TMP / "fallback.json"), MS_SETUP_MARK=str(TMP / "setup-running"),
                  CODESPACE_NAME="test-space", GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN="app.github.dev",
                  HOME=str(TMP), USERPROFILE=str(TMP))
spec = importlib.util.spec_from_file_location("startpage", ROOT / ".devcontainer/startpage/server.py")
sp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sp)
sp.cs.KEY_DIR = TMP / "keys"   # never the real key folder
jobs, saved = [], {}
sp.run_job = lambda title, steps: jobs.append((title, steps))
sp.cs.openrouter_exchange = lambda code, verifier: "sk-or-test" if code == "good" else ""
real_save = sp.cs.save_key
sp.cs.save_key = lambda pid, key: (saved.__setitem__(pid, key), real_save(pid, key))

srv = sp.Server(("127.0.0.1", 18600), sp.H)   # the class the start page really runs (d-3dd775)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = "http://127.0.0.1:18600"
FAIL = 0


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


opener = urllib.request.build_opener(NoRedirect)


def get(path, method="GET", cookie=""):
    try:
        r = opener.open(urllib.request.Request(BASE + path, method=method, data=b"" if method == "POST" else None,
                                               headers={"Cookie": cookie} if cookie else {}))
        return r.status, r.read().decode(), dict(r.headers)
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(), dict(e.headers)


def check(ok, what):
    global FAIL
    print(("PASS " if ok else "FAIL ") + what)
    FAIL |= not ok


check(sp.Server.request_queue_size >= 128 and srv.request_queue_size >= 128,
      "the server's waiting line holds 128 connections, not Python's default 5 (d-3dd775)")
code, page, _ = get("/")
check(code == 200 and 'href="/open/opencode"' in page, "page has the Open OpenCode button")
# Open OpenCode: a fake OpenCode 2.4 server, shaped like the real one (read in its v2.4.2 source and tried on 2.4.2 in
# Linux, 2026-11-29): everything under /api, every request needs the password (user "opencode"), answers wrapped in
# {"data": ...}, chats made with {"location": {"directory": ...}}, sign-in through POST /api/pair + /auth/connect/<code>.
# The newest top-level chat in the course folder is reused, else one is made.
from http.server import BaseHTTPRequestHandler as BH
PW = "pw-test-123"
(TMP / "oc-password").write_text(PW + "\n")
sp.OPENCODE_PASSWORD = TMP / "oc-password"
made, codes = [], []
def b64u(s): return base64.urlsafe_b64encode(s.encode()).decode().rstrip("=")
class FakeOC(BH):
    chats = []
    def log_message(self, *a): pass
    def reply(self, code, obj):
        data = json.dumps(obj).encode(); self.send_response(code); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def authed(self):
        if self.headers.get("Authorization") == "Basic " + base64.b64encode(f"opencode:{PW}".encode()).decode():
            return True
        self.reply(401, {"_tag": "UnauthorizedError", "message": "Authentication required"})
    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        if u.path.startswith("/auth/connect/") and "application/json" in (self.headers.get("Accept") or ""):
            c = u.path.rsplit("/", 1)[1]
            return self.reply(200, {"token": "1799999999.sig"}) if c in codes and not codes.remove(c) else self.reply(401, {})
        if not self.authed(): return
        if u.path != "/api/session": return self.reply(404, {})
        assert urllib.parse.parse_qs(u.query)["directory"] == [str(sp.COURSE)]
        self.reply(200, {"data": FakeOC.chats, "cursor": {}})
    def do_POST(self):
        if not self.authed(): return
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        if self.path == "/api/session":
            made.append(body); return self.reply(200, {"data": {"id": "ses_new", "location": body.get("location")}})
        if self.path == "/api/pair":
            codes.append(f"code{len(codes)}"); return self.reply(200, {"code": codes[-1], "expires_in": 300})
        self.reply(404, {})
oc = sp.ThreadingHTTPServer(("127.0.0.1", 18601), FakeOC); threading.Thread(target=oc.serve_forever, daemon=True).start()
sp.OPENCODE_LOCAL = "http://127.0.0.1:18601"
OC = "https://test-space-4096.app.github.dev"
code, _, h = get("/open/opencode")
mark_cookie = (h.get("Set-Cookie") or "").split(";")[0]
check(code == 302 and h.get("Location") == f"{OC}/auth/connect/code0",
      "Open OpenCode, first tap: OpenCode 2's one-time sign-in link (its 30-day cookie survives a reload)")
check(made == [{"location": {"directory": str(sp.COURSE)}}],
      "Open OpenCode, first tap: makes a chat in the course folder first (top of OpenCode's home list)")
check(mark_cookie.startswith("ms_oc=") and PW not in h.get("Set-Cookie", "") and "HttpOnly" in h.get("Set-Cookie", ""),
      "Open OpenCode, first tap: remembers this browser signed in (private cookie, never the password)")
made.clear(); code, _, h = get("/open/opencode", cookie=mark_cookie)
tok = b64u("opencode:1799999999.sig")
check(code == 302 and h.get("Location") == f"{OC}/server/{b64u(OC)}/session/ses_new?auth_token={tok}" and codes == ["code0"],
      "Open OpenCode, later taps: straight into the chat, signed in by a one-time token (the code is used up)")
check(PW not in h.get("Location", "") and b64u("opencode:" + PW) not in h.get("Location", ""),
      "Open OpenCode: the password itself never goes to the browser")
FakeOC.chats = [{"id": "ses_old", "time": {"updated": 1}}, {"id": "ses_recent", "time": {"updated": 9}},
                {"id": "ses_sub", "parentID": "ses_recent", "time": {"updated": 99}}]
made.clear(); code, _, h = get("/open/opencode", cookie=mark_cookie)
check(code == 302 and f"/session/ses_recent?" in h["Location"] and not made, "Open OpenCode: reuses the newest chat (not a sub-task)")
(TMP / "oc-password").write_text("a-new-password")
PW_OLD, PW = PW, "a-new-password"
code, _, h = get("/open/opencode", cookie=mark_cookie)
check(code == 302 and "/auth/connect/" in h.get("Location", ""), "Open OpenCode: after a new password the browser signs in again")
PW = "not-what-the-file-says"
code, body, _ = get("/open/opencode", cookie=mark_cookie)
check(code == 503, "Open OpenCode: OpenCode refuses the password -> plain advice, no broken tab")
PW = "a-new-password"; (TMP / "oc-password").unlink()
code, body, _ = get("/open/opencode")
check(code == 503, "Open OpenCode: no password file -> plain advice")
(TMP / "oc-password").write_text(PW)
oc.shutdown(); sp.OPENCODE_LOCAL = "http://127.0.0.1:1"
code, body, _ = get("/open/opencode")
check(code == 503 and "Restart OpenCode" in body, "Open OpenCode: OpenCode not running -> plain advice, no broken tab")
# OpenCode 2 has no "opencode web" (2.4.2: "opencode serve" = "Start the v2 API and web server"); every stop and start
# names the command that really runs, or a restart leaves the old server running and starts none
start_sh = (ROOT / ".devcontainer/start.sh").read_text(encoding="utf-8")
restart = " ".join(sum(sp.restart_opencode_steps(), []))
start_cmds = "\n".join(l for l in start_sh.splitlines() if not l.lstrip().startswith("#"))
check("opencode web" not in start_cmds and "opencode serve --port 4096 --hostname 0.0.0.0" in start_cmds
      and 'pgrep -f "^opencode serve"' in start_sh, "start.sh starts OpenCode 2's 'opencode serve' on 4096, open to the Codespace")
check('OPENCODE_PASSWORD="$(cat "$OC_PASS")"' in start_sh and "umask 077" in start_sh
      and ".local/state/metascience/opencode-password" in start_sh,
      "start.sh gives OpenCode the Codespace's own password from a private file (kept across restarts)")
check('pkill -f "^opencode serve"' in restart and "opencode web" not in restart, "Restart OpenCode stops 'opencode serve'")
mac = (ROOT / "setup-mac.sh").read_text(encoding="utf-8")
check('pkill -f "^opencode serve"' in mac and '"^opencode web"' not in mac, "setup-mac.sh --keys in a Codespace stops 'opencode serve'")
check("https://test-space-8787.app.github.dev/" in page, "page links RStudio")
check(page.count('target="_blank"') >= 3, "buttons open new tabs (a tap, so no pop-up blocker)")

# status: no backup, not limited -> says so
code, body, _ = get("/status")
s = json.loads(body)
check(code == 200 and s["limited"] is False and s["backups"] == [], "status: fresh Codespace = ready, no backup")
# limited with a backup
import time
(TMP / "state.json").write_text(json.dumps({"limitedUntil": time.time() * 1000 + 3600_000}))
(TMP / "fallback.json").write_text(json.dumps([{"providerID": "openrouter", "modelID": "x:free", "name": "OpenRouter: x:free", "free": True}]))
s = json.loads(get("/status")[1])
check(s["limited"] is True and s["backups"] == ["OpenRouter: x:free"] and s["until"], "status: used up + backup shown with time")
(TMP / "state.json").write_text(json.dumps({"limitedUntil": time.time() * 1000 - 1000}))
check(json.loads(get("/status")[1])["limited"] is False, "status: an expired limit counts as available again")

# OpenCode still 1.x after the update and a direct setup (start.sh writes the marker, d-1a4dcf), and an add-on that
# did not start (free-ai-switch.js writes state.addon, d-1716fb): both reach the status and the page's words
sp.TOO_OLD = TMP / "opencode-too-old"
s = json.loads(get("/status")[1])
check(s["too_old"] is None and s["addon_error"] is None, "status: OpenCode 2 and a working add-on -> no notice")
sp.TOO_OLD.write_text("1.19.5\n")
check(json.loads(get("/status")[1])["too_old"] == "1.19.5", "status: the too-old marker names the version")
(TMP / "state.json").write_text(json.dumps({"addon": {"ok": False, "error": "this OpenCode lacks session.hook"}}))
check(json.loads(get("/status")[1])["addon_error"] == "this OpenCode lacks session.hook", "status: the add-on's failure reason")
(TMP / "state.json").write_text(json.dumps({"addon": {"ok": True}}))
check(json.loads(get("/status")[1])["addon_error"] is None, "status: a started add-on -> no notice")


def render(status: dict) -> tuple[str, str]:
    """Runs the page's own status script in Node with this status; returns (card class, card text)."""
    import shutil
    import subprocess
    script = get("/")[1].split("<script>")[1].split("</script>")[0].replace("upd();setInterval(upd,5000);", "")
    js = ("const els={};const el=(id)=>els[id]||(els[id]={className:'',innerHTML:'',hidden:false});"
          "globalThis.document={getElementById:el,querySelectorAll:()=>[]};"
          f"globalThis.fetch=async()=>({{json:async()=>({json.dumps(status)})}});"
          + script + ";upd().then(()=>console.log(JSON.stringify([els.ai.className,els.ai.innerHTML])))")
    node = shutil.which("node")
    out = subprocess.run([node, "-e", js], capture_output=True, text=True, timeout=30).stdout if node else '["",""]'
    return tuple(json.loads(out or '["",""]'))


base = {"limited": False, "until": "", "backups": ["OpenRouter: x:free"], "keys": [], "last": "",
        "job": {"running": False, "title": "", "done": "", "ok": None}, "setup": None, "too_old": None, "addon_error": None}
if __import__("shutil").which("node"):
    c, h = render(base)
    check(c == "card ok" and "ready" in h and "too old" not in h and "switch" not in h.split("ready")[0], "page: ready, no notice")
    c, h = render({**base, "too_old": "1.19.5"})
    check(c == "card bad" and "too old (1.19.5)" in h and "new Codespace" in h and "ready" not in h,
          "page: a too-old OpenCode is shown instead of 'ready'")
    c, h = render({**base, "addon_error": "this OpenCode lacks session.hook"})
    check(c == "card warn" and "automatic switch to your own free account is off" in h and "session.hook" in h,
          "page: the add-on failure is shown")
else:
    print("SKIP page rendering: no node")
sp.TOO_OLD.unlink()
(TMP / "state.json").write_text("{}")

# Undecodable bytes in either marker (a half-written or damaged file) read as "no marker", never a crash (d-77562c)
sp.TOO_OLD.write_bytes(bytes([0xFF, 0xFE]) + b"1.19" + bytes([0x80]))
try:
    check(sp.too_old() is None, "status: an undecodable too-old marker reads as none")
except Exception as e:
    check(False, f"status: an undecodable too-old marker crashed: {e!r}")
sp.TOO_OLD.unlink()
keep = sp.OPENCODE_PASSWORD.read_bytes() if sp.OPENCODE_PASSWORD.exists() else None
sp.OPENCODE_PASSWORD.write_bytes(bytes([0xFF, 0x80, 0x81]))
try:
    check(sp.opencode_password() is None, "an undecodable OpenCode password file reads as none")
except Exception as e:
    check(False, f"an undecodable OpenCode password file crashed: {e!r}")
if keep is None:
    sp.OPENCODE_PASSWORD.unlink()
else:
    sp.OPENCODE_PASSWORD.write_bytes(keep)

# OpenRouter sign-in: redirect carries the Codespace's own return address and a PKCE challenge.
# Real OpenRouter (2026-11-13) drops any ?query of the return address and appends only ?code=, so the sign-in id
# must travel in the path (and in a cookie as a second way back); every callback below is shaped that way.
def connect():
    code, _, h = get("/connect/openrouter")
    loc = h.get("Location", "")
    q = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query)
    cb = (q.get("callback_url") or [""])[0]
    return code, loc, q, cb, h.get("Set-Cookie", "")
code, loc, q, cb, ck = connect()
check(code == 302 and loc.startswith("https://openrouter.ai/auth?"), "connect: sends the student to OpenRouter's sign-in")
check(cb.startswith("https://test-space-18600.app.github.dev/callback/openrouter/") and "?" not in cb,
      "connect: comes back to this start page, sign-in id in the path (OpenRouter drops ?query)")
check(q.get("code_challenge_method") == ["S256"] and q.get("code_challenge"), "connect: PKCE challenge present")
state = urllib.parse.urlparse(cb).path.rsplit("/", 1)[1]
check(ck.startswith(f"ms_or={state};") and "HttpOnly" in ck and "Secure" in ck and "SameSite=Lax" in ck,
      "connect: sign-in id also in a private cookie")

# a callback with an unknown state is refused and saves nothing
code, _, _ = get("/callback/openrouter/forged?code=good")
check(code == 400 and not saved, "callback: unknown sign-in refused, nothing saved")
code, body, _ = get("/callback/openrouter?code=good")
check(code == 400 and not saved and "unknown" in body, "callback: no id at all (no path, no cookie) refused")
# the real callback shape (path id, ?code only) saves the key and starts the follow-up job
code, body, _ = get(f"/callback/openrouter/{state}?code=good")
check(code == 200 and saved.get("openrouter") == "sk-or-test", "callback: key saved")
check((TMP / "keys").is_dir() and any((TMP / "keys").iterdir()), "callback: key written to the (test) key folder")
check(jobs and any("backups" in c for st in jobs[-1][1] for c in st), "callback: tests the new key and restarts OpenCode")
# the same state cannot be used twice
code, _, _ = get(f"/callback/openrouter/{state}?code=good")
check(code == 400, "callback: a used sign-in cannot be replayed")
# if the path were lost too, the cookie alone still finds the sign-in
saved.clear(); _, _, _, cb2, ck2 = connect()
code, _, _ = get("/callback/openrouter?code=good", cookie=ck2.split(";")[0])
check(code == 200 and saved.get("openrouter") == "sk-or-test", "callback: cookie alone finds the sign-in")
# Deny on OpenRouter: back without a code -> plain advice, nothing saved
saved.clear(); _, _, _, cb3, _ = connect()
code, body, _ = get(urllib.parse.urlparse(cb3).path)
check(code == 400 and not saved and "Connect again" in body, "callback: no code (Deny) -> plain advice, nothing saved")

code, _, h = get("/restart", "POST")
check(code == 303 and h.get("Location") == "/", "restart button starts the job and returns to the page")

# --- the first setup (15-25 minutes): the start page already runs and says so (2026-11-15: a new Codespace showed
# --- only the editor, and the start page appeared nowhere a student would look)
check(json.loads(get("/status")[1])["setup"] is None, "status: no setup running -> no setup notice")
sp.SETUP_MARK.parent.mkdir(parents=True, exist_ok=True)
sp.SETUP_MARK.write_text("x")
os.utime(sp.SETUP_MARK, (sp.time.time() - 600, sp.time.time() - 600))
check(json.loads(get("/status")[1])["setup"] == 10, "status: setup running for 10 minutes")
code, body, _ = get("/open/opencode")
check(code == 503 and "Still setting up" in body, "Open OpenCode during the setup: 'still setting up', not 'restart'")
check('id="setup"' in get("/")[1], "page has the setup notice")
check(get("/connect/openrouter")[0] == 503, "Connect OpenRouter during the setup: 'still setting up' (no race with the setup)")
jobs_before = len(jobs)
check(get("/restart", "POST")[0] == 503 and len(jobs) == jobs_before, "Restart during the setup: refused, no restart job")
os.utime(sp.SETUP_MARK, (sp.time.time() - 3 * 3600, sp.time.time() - 3 * 3600))
check(json.loads(get("/status")[1])["setup"] is None, "a left-over setup marker (3 hours old) is ignored")
check(get("/open/opencode")[0] != 503 or "Still setting up" not in get("/open/opencode")[1],
      "Open OpenCode with a left-over marker: not blocked by 'still setting up'")
sp.SETUP_MARK.unlink()

# --- the first screen of the Codespace: START-HERE.md, shown as a page with a one-tap link to the start page
dc = (ROOT / ".devcontainer/devcontainer.json").read_text(encoding="utf-8")
check('"openFiles": ["START-HERE.md"]' in dc, "first screen: the Codespace opens START-HERE.md (top of the file list)")
start_here = (ROOT / "START-HERE.md").read_text(encoding="utf-8")
first_link = start_here.split("](", 1)[1].split(")", 1)[0] if "](" in start_here else ""
check(first_link == "http://localhost:4000/", "first screen: its first link is the start page (port 4000)")
vs = (ROOT / ".vscode/settings.json").read_text(encoding="utf-8")
check('"START-HERE.md": "vscode.markdown.preview.editor"' in vs, "first screen: START-HERE.md opens as a page, not source")
check('"chat.disableAIFeatures": true' in vs, "first screen: no Copilot chat panel")
create = (ROOT / ".devcontainer/create.sh").read_text(encoding="utf-8")
check(0 <= create.find("startpage/server.py") < create.find("bash setup-mac.sh"),
      "first setup: the start page starts before the 15-25 minute setup")
check("trap 'rm -f \"$SETUP_MARK\"' EXIT" in create, "first setup: the notice ends when create.sh ends, also on failure")
start_sh = (ROOT / ".devcontainer/start.sh").read_text(encoding="utf-8")
check('rm -f "$SETUP_MARK"' in start_sh and "pgrep" in start_sh, "every start: a marker without a running setup is removed")

srv.shutdown()
print("ALL PASS" if not FAIL else "SOME FAILED")
sys.exit(1 if FAIL else 0)
