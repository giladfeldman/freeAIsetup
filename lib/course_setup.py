"""MetaScience course setup: the cross-platform part (Windows, macOS, Linux).

The shell scripts (setup-windows.ps1, setup-mac.sh) install the base tools; this file then
  config      writes <course>/opencode.json  (a free model that answered, optional providers, MCP tools OFF) and
              sets OpenCode's own automatic update in the student's global OpenCode settings
  keys        guided clickthrough to add optional free AI keys
  check       real end-to-end task that uses every installed tool, and prints a green/red table
  free-model  prints the first OpenCode free model that answers a short test (nothing, exit 1, when none does)
  article-finder  downloads the optional AI skill article-finder (pinned version, checksum checked) and installs it
              for OpenCode, and Claude Code / Codex when chosen (--agents); exit 0 ok, 1 failed, 3 left alone
  consult     the same for the optional AI skill consult (second opinion from another AI model); also exit 4 =
              installed, but its installer found no Python 3.9 or newer

Python 3.10 or newer (the setups run it with uv's Python 3.12; the Codespace start page with the system Python).

Standard library only. Run with:  uv run --no-project python lib/course_setup.py <command> --course <dir>
"""
from __future__ import annotations

import argparse
import datetime as dt
import getpass
import json
import os
import pathlib
import platform
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import urllib.parse
import webbrowser

# the pack's release version (VERSION next to lib/); a hard-coded date here went stale for every report
try:
    SETUP_VERSION = (pathlib.Path(__file__).resolve().parent.parent / "VERSION").read_text(encoding="utf-8").split()[0]
except (OSError, IndexError):
    SETUP_VERSION = "dev"
KEY_DIR = pathlib.Path.home() / ".config" / "metascience" / "keys"

# The approved free AIs live in lib/free-ai.json (signed with the pack; written by tools/sync_free_ai.py from the
# owner's student-pack approvals in the AI gateway). The lists below are the fallback when that file is missing or
# fails its checks, so a damaged file can never stop the setup.
FREE_AI_FILE = pathlib.Path(__file__).with_name("free-ai.json")
# Preferred default models, best first. All are OpenCode free models that need no account.
# Each answered a test question with OpenCode 2.4.2 from Austria on 2026-11-29 (glm-5.3-flash-free, the earlier
# first choice, had been withdrawn). The setup still tests them before using one (free_model).
DEFAULT_MODEL_PREFERENCE = [
    "opencode/deepseek-v4.1-flash-free",
    "opencode/mimo-v2.6-flash-free",
    "opencode/nemotron-3.5-super-vl-free",
]
EU_UNAVAILABLE = ["inkling-2-small-free", "crouton-alpha-free"]
# listed by OpenCode but refused by its server ("Model is unavailable", 2026-11-29): never tried
WITHDRAWN = ["tidepool-alpha-free"]
# Shell commands in the course folder: run without asking (an "ask" prompt froze the keyboard in class, 2026-11-09),
# but deleting files, admin rights and permission changes are refused. Free models ran shell commands in 12 of 20 edit
# runs despite instructions (PolyU Hackathon 2 test 2026-12-03, d-e68c47). The same rules as the AI helper's folder
# (setup-windows.ps1 Start-Doctor, setup-mac.sh start_doctor; tests/course-setup/test_course_permission.py keeps the
# three equal); tests/opencode-canary.py checks with real OpenCode that such a rule refuses "rm".
BASH_RULES = {"*": "allow", "rm *": "deny", "*rm -rf*": "deny", "sudo *": "deny", "chmod *": "deny", "chown *": "deny",
              "dd *": "deny", "mkfs*": "deny", "diskutil *": "deny", "Remove-Item*": "deny", "del *": "deny",
              "rd *": "deny", "rmdir *": "deny", "format *": "deny", "reg *": "deny", "Set-ExecutionPolicy*": "deny"}
# how many free models the setup tests at most, and how long each may take: the setup must not hang on a busy day
FREE_MODEL_TRIES = 4
FREE_MODEL_TIMEOUT = 90
PONG_PROMPT = "Reply with exactly the word PONG"
# OpenRouter's free models reach OpenCode 2 through a provider of our own that lists ONLY them; OpenCode's built-in
# "openrouter" provider (every model, paid ones included) is switched off in the course folder. OpenCode 2 ignores the
# 1.x "whitelist" that did this before (its documentation: "V1 provider fields id, whitelist, and blacklist" are ignored).
OPENROUTER_FREE_ID = "openrouter-free"
OPENROUTER_API = "https://openrouter.ai/api/v1"
# providers OpenCode must never offer in the course folder: Copilot would use (and show) a Codespace's GITHUB_TOKEN
DISABLED_PROVIDERS = ["github-copilot"]
# OpenCode's own providers that also list paid models, whatever way the key arrives (the settings, an environment
# variable such as GROQ_API_KEY, or a sign-in in OpenCode): switched off with a "policies" deny in the course and helper
# folders. The free models come through providers of our own ("<id>-free") that list only them. OpenCode 2 gets
# "disabled_providers" for them too (v2_disabled_providers): local probes 2026-12-04 on 2.4.2 with fake keys from the
# environment found that the deny alone never let a paid model be used, but let OpenCode LIST them in 3 of about 150
# listings in a shared home (0 of about 200 otherwise), and "disabled_providers" alone listed them in 3 of 6; the two
# together listed none (d-d6c1f0). OpenCode 1.x does not get it: there it would also hide the whitelisted free models.
# Every OpenCode provider that reads the same key variable as one we offer is in the list too (OpenCode's catalogue,
# models.dev "env", 2026-12-07): ZHIPU_API_KEY also feeds zhipuai and the coding plans, CLOUDFLARE_ACCOUNT_ID also the
# Cloudflare AI Gateway, which sells paid models (test_every_provider_sharing_a_key_with_an_offered_one_is_switched_off).
# "kilo": OpenCode's own Kilo provider lists Kilo's paid models from KILO_API_KEY (451 of them in a course folder without
# the guard, 0 with it, 2026-12-10); the course reaches Kilo's free gateway only through KILO_ID below.
# "blablador" is not in OpenCode's catalogue (330 providers, 2026-12-22), but its own OpenCode add-on uses that name; the
# course offers only its tested models there (CUSTOM_PROVIDERS).
GUARDED_PROVIDERS = ["openrouter", "groq", "google", "nvidia", "requesty", "zai", "zai-coding-plan", "zhipuai",
                     "zhipuai-coding-plan", "cloudflare-workers-ai", "cloudflare-ai-gateway", "kilo", "blablador"]

# Kilo's free gateway: no account and no key; its limit (200 requests an hour) counts per internet address, so everyone
# on one Wi-Fi shares it, and some of its free models may keep what they are sent (kilo.ai/docs/gateway, read
# 2026-12-07). The very last backup of the free-AI switch (owner decision 2026-12-10, d-dc7307), after the student's own
# accounts and SubQ Savant. OpenCode 2 only: the switch add-on runs only there. Answered in 6 s on OpenCode 2.4.6
# (2026-12-10); one real agent task passed in 100 s (2026-12-07). MS_NO_KILO=1 leaves it out.
KILO_ID = "kilo-free"
KILO_API = "https://ai-gateway.kilo.ai/api/v1"
KILO_MODEL = "kilo-auto/free"
KILO_LABEL = "Kilo free gateway (no account; shared by everyone on this internet connection)"

# Optional providers: id, display name, key page, model-name hints for the key test (first match wins)
PROVIDERS = [
    ("openrouter", "OpenRouter", "https://openrouter.ai/keys", [":free"]),
    ("groq", "Groq", "https://console.groq.com/keys", ["gpt-oss-120b", "gpt-oss", "llama"]),
    ("google", "Google AI Studio (Gemini)", "https://aistudio.google.com/apikey", ["flash-lite", "flash"]),
    ("nvidia", "NVIDIA (build.nvidia.com)", "https://build.nvidia.com/settings/api-keys", ["glm-5.3-flash", "nemotron", "kimi"]),
    ("requesty", "Requesty", "https://app.requesty.ai/api-keys", ["nemotron-3-ultra"]),
    ("zai", "Z.ai", "https://z.ai/manage-apikey/apikey-list", ["glm-4.7-flash"]),
    ("cloudflare-workers-ai", "Cloudflare Workers AI", "https://dash.cloudflare.com/?to=/:account/ai/workers-ai",
     ["glm-4.7-flash"]),
    # last on purpose: up about 90% of the time in the 90 days before 2026-12-22, so never a student's only service
    ("blablador", "Blablador (German research centre)", "https://token.blablador.fz-juelich.de", ["alias-code", "alias-large"]),
]
# The free models of each provider other than OpenRouter (whose free models are read from its price list) and the
# address of its OpenAI-style service. Only these are offered; lib/free-ai.json replaces them (load_free_ai).
FREE_MODELS = {
    "groq": ["openai/gpt-oss-120b", "openai/gpt-oss-20b", "qwen/qwen3.8-27b"],
    "google": ["gemini-3.8-flash", "gemini-4-hydrogen", "gemini-3.6-flash", "gemini-3.5-flash-lite", "gemma-4-31b-it",
               "gemma-4-26b-a4b-it"],
    "nvidia": ["moonshotai/kimi-k3.1-pro", "z-ai/glm-5.3-flash", "nvidia/nemotron-3-ultra-550b-a55b",
               "minimaxai/minimax-m3.1-flash", "nvidia/nemotron-3.5-super-vl-120b-a12b", "stepfun-ai/step-5-preview",
               "poolside/laguna-xs-2.1"],
    # piloted 2026-12-07 (OpenCode 2.4.5 fixed a real bug with each; tests/course-setup/test_v2_config.py PILOTED)
    "requesty": ["nvidia/nemotron-3-ultra-550b-a55b"],
    "zai": ["glm-4.7-flash"],
    "cloudflare-workers-ai": ["@cf/zai-org/glm-4.7-flash"],
    # piloted 2026-12-22 with OpenCode 2.6.6 (alias-code 4 of 4 runs, alias-large 2 of 2). alias-fast is left out: in one
    # of its 2 runs it rewrote the whole file and made the mean of an empty list 0. The aliases are the service's stable
    # names; the model behind one changes without notice (that day alias-code was Qwen3.8-27B in the service's
    # documentation and Qwen4-35B-A3B-FP8 in its live list; the last two alias-code runs were on the latter).
    "blablador": ["alias-code", "alias-large"],
}
PROVIDER_API = {
    "groq": "https://api.groq.com/openai/v1",
    "google": "https://generativelanguage.googleapis.com/v1beta/openai",
    "nvidia": "https://integrate.api.nvidia.com/v1",
    "requesty": "https://router.requesty.ai/v1",
    "zai": "https://api.z.ai/api/paas/v4",
    # each student's own account ID goes where {account} stands (ACCOUNT_PROVIDERS, provider_api)
    "cloudflare-workers-ai": "https://api.cloudflare.com/client/v4/accounts/{account}/ai/v1",
    "blablador": "https://api.blablador.fz-juelich.de/v1",
}
# providers OpenCode's own catalogue does not have: OpenCode 1.x needs the whole provider written out (free_provider)
CUSTOM_PROVIDERS = ("blablador",)
# what the service states for a model (Blablador's models page and OpenCode guide, read 2026-12-22): with it OpenCode
# shortens a long chat in time instead of being refused
MODEL_LIMITS = {"blablador": {"alias-code": {"context": 262144, "output": 16384},
                              "alias-large": {"context": 262144, "output": 16384}}}
# the only host each provider's key may be sent to; lib/free-ai.json cannot change these (free_ai_problems)
API_HOSTS = {pid: urllib.parse.urlsplit(url).hostname for pid, url in PROVIDER_API.items()}
# the only host each provider's key page may be on (the student is sent there to make a key): taken from the built-in
# list above, which lib/free-ai.json cannot change (d-a1ee8d)
KEY_PAGE_HOSTS = {pid: urllib.parse.urlsplit(url).hostname for pid, _n, url, _h in PROVIDERS}
# providers whose address holds the student's own account ID (Cloudflare: .../accounts/<32 hex digits>/ai/v1), asked
# for with the key and saved beside it; without it the provider is left out (its own provider stays switched off)
ACCOUNT_PROVIDERS = ("cloudflare-workers-ai",)
ACCOUNT_ID = re.compile(r"[0-9a-f]{32}")
# The add-on in the course folder (.opencode/plugins/free-ai-switch.js) reads this: the free models from the
# student's own accounts that answered the setup's test, best first.
FALLBACK_FILE = pathlib.Path.home() / ".config" / "metascience" / "free-ai-fallback.json"


def free_ai_problems(doc) -> list[str]:
    """Why lib/free-ai.json cannot be used (empty list = fine). Its own guards, whatever the file says."""
    import re
    bad = []
    if not isinstance(doc, dict):
        return ["not a JSON object"]
    ids = re.compile(r"^[a-z0-9][a-z0-9.-]{0,40}$")
    # an OpenCode free model id, never an empty or blank one (an empty entry once matched every model, review
    # 2026-12-05); the withdrawn and EU lists name whole models (skipped_model, d-11df3c)
    oc_id = re.compile(r"[a-z0-9][\w.:/-]{0,79}-free")
    of = doc.get("opencode_free")
    if not isinstance(of, list) or not of or not all(isinstance(m, str) and oc_id.fullmatch(m) for m in of):
        bad.append("opencode_free must be a non-empty list of OpenCode model ids ending in -free")
    for key in ("opencode_free_eu_unavailable", "opencode_free_withdrawn"):
        lst = doc.get(key, [])
        if not isinstance(lst, list) or not all(isinstance(m, str) and oc_id.fullmatch(m) for m in lst):
            bad.append(f"{key} must be a list of OpenCode model ids ending in -free")
    if not bad:   # the withdrawn and EU lists must leave the course at least one of its own free models (d-11df3c)
        skip = set(doc.get("opencode_free_eu_unavailable", [])) | set(doc.get("opencode_free_withdrawn", []))
        if all(m in skip for m in of):
            bad.append("opencode_free has no model left once the withdrawn and EU-unavailable ones are taken out")
    provs = doc.get("providers")
    if not isinstance(provs, list):
        return bad + ["providers must be a list"]
    for pr in provs:
        if not isinstance(pr, dict) or not isinstance(pr.get("id"), str) or not ids.match(pr["id"]):
            bad.append(f"provider without a valid id: {pr!r:.60}")
            continue
        pid = pr["id"]
        if sum(isinstance(x, dict) and x.get("id") == pid for x in provs) > 1:
            bad.append(f"{pid}: listed twice")
        if re.search(r"anthropic|claude", pid + " " + str(pr.get("hints", "")), re.I):
            bad.append(f"{pid}: Anthropic/Claude is never offered")
        if "card" in str(pr.get("signup", "")).lower():
            bad.append(f"{pid}: a provider that needs a card is never offered")
        try:   # the student opens this page: only the provider's own host (d-a1ee8d)
            kp = urllib.parse.urlsplit(str(pr.get("key_page", "")))
            kp_ok = (kp.scheme == "https" and kp.hostname is not None and kp.hostname == KEY_PAGE_HOSTS.get(pid)
                     and kp.port is None and kp.username is None and kp.password is None)
        except ValueError:
            kp_ok = False
        if not kp_ok:
            bad.append(f"{pid}: key_page must be an https address on {KEY_PAGE_HOSTS.get(pid, 'its own host')}")
        # shown in messages and on the start page: plain text, never markup, braces or control characters (d-a1ee8d)
        if "name" in pr and not (isinstance(pr["name"], str) and pr["name"].strip() and pr["name"].isprintable()
                                 and not re.search(r"[{}<>]", pr["name"])):
            bad.append(f"{pid}: name must be plain text")
        h = pr.get("hints")
        hints_ok = isinstance(h, list) and bool(h) and all(isinstance(x, str) and re.fullmatch(r"[\w.:/-]{1,80}", x)
                                                           for x in h)
        if not hints_ok:   # checked once: a non-string hint must be refused here, never raise below
            bad.append(f"{pid}: hints must be a non-empty list")
        if pid == "openrouter" and h != [":free"]:
            bad.append("openrouter: only its :free models may be used")
        if pid != "openrouter":
            # a provider the money guard does not switch off would leave OpenCode's own provider, with every paid
            # model, live with the student's key on OpenCode 2 (2026-12-05)
            if pid not in GUARDED_PROVIDERS:
                bad.append(f"{pid}: not one of the providers the money guard switches off ({', '.join(GUARDED_PROVIDERS)})")
            fm = pr.get("free_models")
            # "@" for Cloudflare's names (@cf/zai-org/glm-4.7-flash)
            if not isinstance(fm, list) or not fm or not all(isinstance(x, str) and re.fullmatch(r"@?[\w.:/-]{1,80}", x)
                                                             for x in fm):
                bad.append(f"{pid}: free_models must be a non-empty list of model ids (only these are offered)")
            elif hints_ok and not any(x in m for x in h for m in fm):
                bad.append(f"{pid}: no hint matches one of its free_models")
            # the student's key goes to this address: only the provider's own host (https://api.groq.com.evil.example
            # passed the old startswith check)
            try:   # a malformed address (bad port, broken brackets) raises here: a problem, never a crash
                api = urllib.parse.urlsplit(str(pr.get("api", "")))
                ok = (api.scheme == "https" and api.hostname == API_HOSTS.get(pid) and api.port is None
                      and api.username is None and api.password is None)
            except ValueError:
                ok = False
            if not ok:
                bad.append(f"{pid}: api must be an https address on {API_HOSTS.get(pid, 'its own host')}")
            # the student's account ID goes only where the address needs it: never a fixed account of someone else's
            elif ("{account}" in str(pr.get("api"))) != (pid in ACCOUNT_PROVIDERS):
                bad.append(f"{pid}: api must hold {{account}} exactly when the provider needs the student's account ID")
    return bad


def load_free_ai() -> None:
    """Replace the built-in lists with lib/free-ai.json when that file passes free_ai_problems."""
    global DEFAULT_MODEL_PREFERENCE, EU_UNAVAILABLE, WITHDRAWN, PROVIDERS, FREE_MODELS, PROVIDER_API
    try:
        doc = json.loads(FREE_AI_FILE.read_text(encoding="utf-8"))
    except Exception:
        return
    try:   # a list the checks cannot even read keeps the built-in lists (setup must still start)
        if free_ai_problems(doc):
            return
    except Exception:
        return
    DEFAULT_MODEL_PREFERENCE = ["opencode/" + m for m in doc["opencode_free"]]
    EU_UNAVAILABLE = [m for m in doc.get("opencode_free_eu_unavailable", []) if isinstance(m, str)]
    WITHDRAWN = [m for m in doc.get("opencode_free_withdrawn", []) if isinstance(m, str)]
    PROVIDERS = [(p["id"], str(p.get("name") or p["id"]), p["key_page"], list(p["hints"])) for p in doc["providers"]]
    FREE_MODELS = {p["id"]: list(p["free_models"]) for p in doc["providers"] if p["id"] != "openrouter"}
    PROVIDER_API = {p["id"]: p["api"] for p in doc["providers"] if p["id"] != "openrouter"}


load_free_ai()


# MCP tools: configured but switched OFF. A student switches one on by changing "enabled" to true.
# Each entry: name -> (command list, what it does). Commands run with uvx / npx / Rscript.
MCP_SERVERS = {
    "fetch": (["uvx", "mcp-server-fetch"], "read web pages as text (official MCP reference server)"),
    "markitdown": (["uvx", "markitdown-mcp"], "convert PDF/Word/Excel files to text (Microsoft)"),
    "papers": (["uvx", "paper-search-mcp"], "search and download papers: arXiv, PubMed, Crossref, OpenAlex, Semantic Scholar (community)"),
    "zotero": (["uvx", "zotero-mcp"], "read your Zotero library; Zotero must be open (community)"),
    "browser": (["npx", "-y", "@playwright/mcp@latest"], "control a web browser: open journal pages, click, download (Microsoft)"),
    "r": (["Rscript", "-e", "mcptools::mcp_server()"], "run R code in R / RStudio (Posit)"),
}

IS_WIN = os.name == "nt"


def exe(name: str) -> str | None:
    return shutil.which(name)


FREE_LIMIT = "free usage limit reached"   # OpenCode's free models refusing this internet address


_LIVE: set = set()   # the commands running now, each as the function that stops it with its children


def stop_with_us() -> None:
    """Mac and Linux: a command runs in a group of its own, so the closed Terminal window (SIGHUP) or a stop request
    (SIGTERM) reaches only this program. Stop the command first, then end as before. A signal the caller switched off
    (nohup) stays off."""
    if os.name == "nt":
        return

    def end(num, _frame) -> None:
        for stop in list(_LIVE):
            stop()
        signal.signal(num, signal.SIG_DFL)
        os.kill(os.getpid(), num)

    for s in (signal.SIGHUP, signal.SIGTERM):
        if signal.getsignal(s) == signal.SIG_DFL:
            signal.signal(s, end)


def tree_stopper(p: subprocess.Popen):
    """A function that stops a command with its children, not just the parent."""
    def kill() -> None:
        if os.name == "nt":
            subprocess.run(["taskkill", "/T", "/F", "/PID", str(p.pid)], capture_output=True)
        else:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except OSError:
                p.kill()
    return kill


def sh(cmd: list[str], cwd: pathlib.Path | None = None, timeout: int = 120,
       stop_on: tuple[str, ...] = (), more_env: dict[str, str] | None = None) -> tuple[int, str]:
    """Run a command, return (exit code, combined output). Never raises.
    stop_on: lower-case phrases; when an output line contains one, the command is stopped (exit 125)."""
    found = exe(cmd[0])
    if not found:
        return 127, f"{cmd[0]} not found on PATH"
    env = None
    if cwd is not None:
        # OpenCode takes its project folder from $PWD, not the real working folder; Popen(cwd=...) leaves $PWD
        # pointing where the setup was started (Codemagic Mac 2026-11-09: the AI looked in the kit's own folder).
        env = dict(os.environ, PWD=str(pathlib.Path(cwd).resolve()))
    if more_env:
        env = dict(env or os.environ, **more_env)
    try:
        p = subprocess.Popen([found, *cmd[1:]], cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             text=True, encoding="utf-8", errors="replace", stdin=subprocess.DEVNULL,
                             start_new_session=os.name != "nt")   # its own group, so kill() reaches its children
    except OSError as e:
        return 126, str(e)
    # Read output on a thread and go by the command's own exit: a leftover child process (seen with
    # `uv run` on a fresh Windows account) can hold the output pipe open long after the command ended.
    chunks: list[str] = []
    hit = threading.Event()

    def read() -> None:
        for line in iter(p.stdout.readline, ""):
            chunks.append(line)
            if stop_on and any(s in line.lower() for s in stop_on):
                hit.set()

    kill = tree_stopper(p)
    reader = threading.Thread(target=read, daemon=True)
    reader.start()
    _LIVE.add(kill)
    import time
    end = time.monotonic() + timeout
    try:
        while p.poll() is None and not hit.is_set() and time.monotonic() < end:
            time.sleep(0.5)
    except KeyboardInterrupt:   # Ctrl+C no longer reaches a command in its own group by itself
        kill()
        raise
    finally:
        _LIVE.discard(kill)
    if p.poll() is not None:
        reader.join(10)
        return p.returncode, "".join(chunks)
    kill()
    reader.join(5)
    if hit.is_set():
        return 125, "".join(chunks)
    return 124, f"timed out after {timeout}s. {''.join(chunks)}"


_OC_MAJOR: int | None = None
_OC_MINOR: int | None = None


def oc_major() -> int:
    """The major version of the opencode on PATH (asked once). OpenCode 2 prints "opencode v2.4.2", 1.x "1.19.6";
    an answer we cannot read counts as 2, the version the setup installs."""
    global _OC_MAJOR, _OC_MINOR
    if _OC_MAJOR is None:
        code, out = sh(["opencode", "--version"], timeout=60)
        # the line that is the version, never a number in a warning above it ("glibc 2.39 ...")
        m = re.search(r"^\s*(?:opencode\s+)?v?(\d+)\.(\d+)\.\d+\S*\s*$", out, re.M | re.I) if code == 0 else None
        _OC_MAJOR, _OC_MINOR = (int(m.group(1)), int(m.group(2))) if m else (2, None)
    return _OC_MAJOR


def oc_refuses_new_keys() -> bool:
    """True for an OpenCode older than 1.19: it answers "Configuration is invalid ... Unrecognized key" to "policies",
    "providers" and (global settings) "update" and then starts in no folder (1.18.11 tested 2026-11-30; 1.19.6 and 2.x
    accept them). An unreadable version counts as accepting."""
    oc_major()
    return _OC_MAJOR == 1 and _OC_MINOR is not None and _OC_MINOR < 19


def oc(sub: list[str], rest: list[str] = (), logs: bool = False) -> list[str]:
    """An opencode command for the installed version. OpenCode 2 needs --standalone on every scripted run/models/mcp
    call (without it the call starts, or attaches to, a background service that outlives it) and takes --log-level in
    lower case; OpenCode 1.x refuses --standalone and takes only DEBUG/INFO/WARN/ERROR (both tested 2026-11-29)."""
    v2 = oc_major() >= 2
    flags = (["--print-logs", "--log-level", "warn" if v2 else "WARN"] if logs else []) + (["--standalone"] if v2 else [])
    return ["opencode", *sub, *flags, *rest]


def provider_lines(out: str, provider: str) -> list[str]:
    return [ln.strip() for ln in out.splitlines() if ln.strip().startswith(provider + "/")]


SERVED_LIST_SECONDS = 90


def served_models(provider: str, cwd: pathlib.Path, seconds: int = SERVED_LIST_SECONDS) -> tuple[int, str]:
    """The model list from an OpenCode 2 server of our own, asked until it holds the provider: (exit code, output).
    OpenCode 2.7.0 gives its add-ons 5 seconds and then refuses the list ("No plugins were active in ... after 5s, so
    the result would be incomplete"): on a busy computer 14 of 14 "models --standalone" calls failed on 2027-01-02,
    while a server that stays up had the whole list within 4 seconds. The server answers this computer only, with a
    password of its own, and is stopped before this returns."""
    import secrets
    import socket
    import time
    found = exe("opencode")
    if not found:
        return 127, "opencode not found on PATH"
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    no_proxy = ",".join(x for x in (os.environ.get("NO_PROXY") or os.environ.get("no_proxy") or "", "127.0.0.1") if x)
    own = {"OPENCODE_PASSWORD": secrets.token_hex(16), "NO_PROXY": no_proxy, "no_proxy": no_proxy}
    try:
        p = subprocess.Popen([found, "serve", "--hostname", "127.0.0.1", "--port", str(port)], cwd=cwd,
                             env=dict(os.environ, PWD=str(pathlib.Path(cwd).resolve()), **own),
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=os.name != "nt")
    except OSError as e:
        return 126, str(e)
    kill = tree_stopper(p)
    _LIVE.add(kill)
    code, out = 1, "the OpenCode server ended by itself"
    end = time.monotonic() + seconds
    try:
        while p.poll() is None and time.monotonic() < end:
            left = max(5, int(end - time.monotonic()))
            code, out = sh(["opencode", "models", "--server", f"http://127.0.0.1:{port}"], cwd=cwd,
                           timeout=min(30, left), more_env=own)
            if code == 0 and provider_lines(out, provider):
                break
            time.sleep(1)
    finally:
        _LIVE.discard(kill)
        kill()
    return code, out


def list_models(provider: str, cwd: pathlib.Path, record=None) -> list[str]:
    """The models OpenCode offers for one provider. OpenCode 2's "models <provider>" prints its help instead, so it
    lists every provider and the lines are filtered here; 1.x takes the provider name."""
    # OpenCode 2 in a fresh home lists a provider of ours (openrouter-free, groq-free, ...) only from its 3rd listing on: it sets the
    # provider up in the background (measured 2026-11-30: 0, 0, 10, 10 models). An empty list is asked again, twice.
    # Re-measured 2026-11-30 (review, fresh home, 2.4.2): 0,0,0,10,10,0,10,0, so three listings can all be empty
    # (the test_openrouter_whitelist run failed 3 of 3); our own provider gets up to 8 listings, any other 3.
    for _ in range(8 if provider.endswith("-free") else 3):
        code, out = sh(oc(["models"]) if oc_major() >= 2 else ["opencode", "models", provider], cwd=cwd, timeout=120)
        mine = provider_lines(out, provider)
        if mine or code != 0:
            break
    if code != 0 and oc_major() >= 2:   # OpenCode 2.7.0 on a busy computer (d-8a2556)
        if record:
            record(f"models {provider} (refused; asking an OpenCode server)", code, out)
        code, out = served_models(provider, cwd)
        mine = provider_lines(out, provider)
    if record:   # the provider's list goes to the log, so a missing model can be traced (bad key, names not in the list)
        record(f"models {provider}", code, "\n".join(mine) if code == 0 else out)
    return mine if code == 0 else []


ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")


def answered_pong(out: str) -> bool:
    """True when a line of the answer is the word PONG (an error message that quotes the question does not count)."""
    return any(re.fullmatch(r"\W*PONG\W*", ANSI.sub("", ln).strip(), re.I) for ln in out.splitlines())


def last_line(out: str) -> str:
    lines = [ln.strip() for ln in ANSI.sub("", out).splitlines() if ln.strip()]
    return lines[-1][:120] if lines else ""


def skipped_model(m: str) -> bool:
    """An OpenCode free model the setup never uses: EU-unavailable or withdrawn. The lists name whole models
    ("tidepool-alpha-free"), compared exactly: a part of a name ("h-free") once matched every "...flash-free" model,
    so no free model was tested at all (d-11df3c)."""
    return m.removeprefix("opencode/") in EU_UNAVAILABLE + WITHDRAWN


def free_model_candidates(listed: list[str]) -> list[str]:
    """OpenCode's free models in the order to test them: the pack's preference, then the rest as listed, the backup
    models (OWN_LIMIT_FREE) last; never one that is EU-unavailable or withdrawn; at most FREE_MODEL_TRIES, and then
    the backups, which must stay reachable when all of those are down."""
    free = [m for m in listed if m.startswith("opencode/") and m.endswith("-free")
            and not skipped_model(m)]
    main = [m for m in DEFAULT_MODEL_PREFERENCE if m in free and m not in OWN_LIMIT_FREE] + [
        m for m in free if m not in DEFAULT_MODEL_PREFERENCE and m not in OWN_LIMIT_FREE]
    return main[:FREE_MODEL_TRIES] + [m for m in OWN_LIMIT_FREE if m in free]


def free_model(log=print, record=None) -> tuple[str | None, list[str]]:
    """The first OpenCode free model that answers PONG, and the free models OpenCode listed. Tested in an empty folder,
    so no course add-on or older settings take part. A listed model can still be gone from the server (glm-5.3-flash-free,
    2026-11-29): only an answer counts."""
    with tempfile.TemporaryDirectory(prefix="ms-free-model-", ignore_cleanup_errors=True) as tmp:
        listed = list_models("opencode", pathlib.Path(tmp), record)
        # no list at all: the course's own preferred models are tried; only an answer counts
        for m in free_model_candidates(listed) or free_model_candidates(DEFAULT_MODEL_PREFERENCE):
            code, out = sh(oc(["run"], ["-m", m, PONG_PROMPT]), cwd=pathlib.Path(tmp), timeout=FREE_MODEL_TIMEOUT)
            if record:
                record(f"free model test {m}", code, out)
            if answered_pong(out):
                return m, listed
            log(f"note: {m} did not answer ({last_line(out) or f'exit {code}'})")
    return None, listed


def is_free_model(m: str) -> bool:
    """True for a model the course may use from a student's key: OpenRouter's ":free" ones, and for the other
    providers (theirs, or ours named "<id>-free") only the models on the course's free list."""
    if not isinstance(m, str):
        return False
    prov, _, mid = m.partition("/")
    base = prov[:-5] if prov.endswith("-free") else prov
    if base == "openrouter":
        return m.endswith(":free")
    if base in FREE_MODELS:
        return mid in FREE_MODELS[base]
    return False


def picks(models: list[str], hints: list[str], n: int) -> list[str]:
    """Up to n free models that match the hints, in the hints' order."""
    # every provider also lists paid models (OpenRouter, Groq, Google, NVIDIA): only ever use the free ones, never fall
    # back to another model
    models = [m for m in models if is_free_model(m)]
    out = []
    for h in hints:
        for m in models:
            if h in m and m not in out:
                out.append(m)
    # never an arbitrary model from the catalogue: it could be a paid one (consult, Sol, 2026-11-10)
    return out[:n]


def pick(models: list[str], hints: list[str]) -> str | None:
    found = picks(models, hints, 1)
    return found[0] if found else None


def catalog_id(pid: str) -> str:
    """The provider name OpenCode shows in the course folder: with OpenCode 2 the free models of OpenRouter, Groq, Google
    and NVIDIA come through providers of our own ("<id>-free"; OpenCode's built-in ones are switched off there)."""
    return f"{pid}-free" if pid in GUARDED_PROVIDERS and oc_major() >= 2 else pid


def _all_zero(pricing) -> bool:
    # free means both prices are given and nothing costs anything; a list without one of them says nothing
    if not isinstance(pricing, dict) or not {"prompt", "completion"} <= pricing.keys():
        return False
    try:
        return all(float(v) == 0 for v in pricing.values())
    except (TypeError, ValueError):
        return False


def openrouter_free_models(timeout: int = 60) -> dict[str, dict]:
    """OpenRouter's free models from its public model list (no key needed). Empty when the list cannot be read."""
    import urllib.request
    try:
        req = urllib.request.Request(OPENROUTER_API + "/models", headers={"User-Agent": "MetaScience-setup"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            data = json.load(r).get("data", [])
    except Exception:
        return {}
    return openrouter_free_entries(data)


def openrouter_free_entries(data) -> dict[str, dict]:
    """From OpenRouter's model list: the models free by name (":free") AND by price (every price 0) that can use tools
    (the course's tasks read and write files), each in OpenCode 2's model shape with the limits OpenRouter states."""
    out: dict[str, dict] = {}
    for m in data if isinstance(data, list) else []:
        try:   # one entry of a wrong shape is skipped, never a stop: the fallbacks still run (review 2026-12-05)
            mid, entry = _openrouter_entry(m)
        except (TypeError, AttributeError, ValueError):
            continue
        if mid:
            out[mid] = entry
    return out


def _openrouter_entry(m) -> tuple[str | None, dict]:
    """One model of OpenRouter's list as (id, entry), or (None, {}) when it is not a free model that can use tools."""
    mid = m.get("id") if isinstance(m, dict) else None
    if not isinstance(mid, str) or not mid.endswith(":free") or not _all_zero(m.get("pricing")):
        return None, {}
    params = m.get("supported_parameters")
    if not isinstance(params, list) or "tools" not in params:
        return None, {}
    arch, top = m.get("architecture"), m.get("top_provider")
    ins = arch.get("input_modalities") if isinstance(arch, dict) else None
    ins = ins if isinstance(ins, list) else []   # a text here would match "image" inside "no images"
    entry: dict = {"capabilities": {"tools": True, "input": [x for x in ("text", "image") if x in ins] or ["text"],
                                    "output": ["text"]}}
    ctx = m.get("context_length")
    mx = top.get("max_completion_tokens") if isinstance(top, dict) else None
    if isinstance(ctx, int) and not isinstance(ctx, bool) and ctx > 0:
        entry["limit"] = {"context": ctx}
        if isinstance(mx, int) and not isinstance(mx, bool) and 0 < mx <= ctx:
            entry["limit"]["output"] = mx
    return mid, entry


def money_guard(key_ref: str | None, free: dict[str, dict]) -> dict:
    """The settings that leave only OpenRouter's free models selectable, for OpenCode 2 and 1.x alike:
    - "policies": OpenCode 2 switches off its built-in "openrouter" provider (every model, paid ones included), also
      when the student signed in to OpenRouter in OpenCode itself; always written;
    - "providers": OpenCode 2 gets our own provider that lists only the free models; a model OpenRouter adds later,
      paid or free, is not in it until the setup runs again and checks its price;
    - "provider": OpenCode 1.x ignores the two above and shows only the "whitelist" (OpenCode 2 ignores the whitelist).
    Proven with OpenCode 2.4.2: tests/course-setup/test_v2_money_guard.py (a paid model named with -m is refused)."""
    cfg: dict = {"policies": deny_policies()}
    if key_ref:
        cfg["provider"] = {"openrouter": {"options": {"apiKey": key_ref}, "whitelist": sorted(free)}}
        if free:
            cfg["providers"] = {OPENROUTER_FREE_ID: {
                "package": "@opencode/ai/providers/openai-compatible",
                "name": "OpenRouter (free models only)",
                "settings": {"baseURL": OPENROUTER_API, "apiKey": key_ref},
                "models": {mid: free[mid] for mid in sorted(free)}}}
    return cfg


def v2_disabled_providers() -> list[str]:
    """The providers the course folder switches off with "disabled_providers" on OpenCode 2 (see GUARDED_PROVIDERS)."""
    return list(DISABLED_PROVIDERS) + list(GUARDED_PROVIDERS)


def provider_lists(cfg: dict, major: int) -> dict:
    """Set the providers OpenCode may use in the course folder (OpenCode 1.19 and newer), on the settings write_config
    is about to write:
    - "disabled_providers": the ones switched off by name (GitHub Copilot; on OpenCode 2 also GUARDED_PROVIDERS);
    - "enabled_providers": the ONLY ones OpenCode may use at all: its own free models ("opencode") and the course's
      providers in these settings (OpenCode 2: our "<id>-free" providers; 1.x: the providers with a course key and their
      whitelist). Any other provider OpenCode knows (Anthropic, OpenAI, DeepSeek, ...) would otherwise show its paid
      models from a student's own key in an environment variable, an OpenCode sign-in or their settings (d-5ac597,
      tests/course-setup/test_v2_allow_list.py). On 1.x it also hides a guarded provider whose key comes only from the
      environment and so has no whitelist (d-d55c21)."""
    cfg["disabled_providers"] = v2_disabled_providers() if major >= 2 else list(DISABLED_PROVIDERS)
    ours = cfg.get("providers") if major >= 2 else cfg.get("provider")
    cfg["enabled_providers"] = ["opencode"] + sorted(p for p in (ours or {}) if p not in cfg["disabled_providers"])
    return cfg


def free_entry(pid: str = "", model: str = "") -> dict:
    """A free model in a provider of ours: it can use tools (the course's tasks read and write files; an entry without
    "tools" left OpenCode without them, d-1716fb), with its limits when they are known (MODEL_LIMITS)."""
    entry: dict = {"capabilities": {"tools": True, "input": ["text"], "output": ["text"]}}
    limit = MODEL_LIMITS.get(pid, {}).get(model)
    if limit:
        entry["limit"] = dict(limit)
    return entry


def deny_policies() -> list[dict]:
    """OpenCode 2 switches off its own providers that list paid models (GUARDED_PROVIDERS), also when the key comes from
    an environment variable or a sign-in in OpenCode itself."""
    return [{"action": "provider.use", "resource": pid, "effect": "deny"} for pid in GUARDED_PROVIDERS]


def kilo_provider() -> dict | None:
    """Our provider for Kilo's free gateway on OpenCode 2 (no key: it sends none), listing only its free model; None
    when MS_NO_KILO=1 or on OpenCode 1.x, where the free-AI switch does not run."""
    if os.environ.get("MS_NO_KILO") == "1" or oc_major() < 2:
        return None
    return {"package": "@opencode/ai/providers/openai-compatible", "name": "Kilo (free gateway, no account)",
            "settings": {"baseURL": KILO_API}, "models": {KILO_MODEL: free_entry()}}


def free_provider(pid: str, key_ref: str, api: str | None = None) -> tuple[dict, dict]:
    """The course settings for a key of a provider other than OpenRouter, showing only that provider's free models:
    - for OpenCode 1.x: its own provider with the key and a "whitelist" of the free models;
    - for OpenCode 2 (which ignores the whitelist and whose own provider is switched off, deny_policies): a provider of
      ours, "<id>-free", that lists only the free models.
    api: the service's address (default provider_api; a provider whose address needs the student's account ID raises
    ValueError without one). Proven with OpenCode 2: tests/course-setup/test_v2_money_guard.py (a paid model named with
    -m is refused)."""
    free = FREE_MODELS[pid]
    api = api or provider_api(pid)
    if not api:
        raise ValueError(f"{pid}: no account ID saved")
    v1 = {"options": {"apiKey": key_ref}, "whitelist": list(free)}
    if pid in ACCOUNT_PROVIDERS:   # OpenCode's own provider would read the account from CLOUDFLARE_ACCOUNT_ID instead
        v1["options"]["baseURL"] = api
    name = dict((p, n) for p, n, _u, _h in PROVIDERS).get(pid, pid)
    if pid in CUSTOM_PROVIDERS:   # OpenCode 1.x knows neither its address nor its models
        v1.update(npm="@ai-sdk/openai-compatible", name=f"{name} (free models only)", models={
            m: {"name": m, "tool_call": True, **({"limit": dict(MODEL_LIMITS[pid][m])} if m in MODEL_LIMITS.get(pid, {}) else {})}
            for m in free})
        v1["options"]["baseURL"] = api
    v2 = {"package": "@opencode/ai/providers/openai-compatible", "name": f"{name} (free models only)",
          "settings": {"baseURL": api, "apiKey": key_ref},
          "models": {m: free_entry(pid, m) for m in free}}
    return v1, v2


def account_path(pid: str) -> pathlib.Path:
    return KEY_DIR / f"{pid}.account"


def account_of(pid: str) -> str | None:
    """The account ID saved for a provider whose address needs one (ACCOUNT_PROVIDERS), or None."""
    try:
        a = account_path(pid).read_text(encoding="utf-8").strip()
    except OSError:
        return None
    return a if ACCOUNT_ID.fullmatch(a) else None


def save_account(pid: str, raw: str) -> bool:
    """Save a pasted account ID (spaces and capitals are forgiven). Anything but 32 hex digits is refused: it goes into
    the address the key is sent to. True when saved."""
    a = clean_key(raw or "").lower()
    if not ACCOUNT_ID.fullmatch(a):
        return False
    save_key(pid, a, account_path(pid))
    return True


def provider_api(pid: str) -> str | None:
    """The address of a provider's service, with the student's account ID filled in where it needs one (None when that
    account ID is not saved)."""
    url = PROVIDER_API.get(pid)
    if url and "{account}" in url:
        a = account_of(pid)
        return url.replace("{account}", a) if a else None
    return url


def global_opencode_config() -> pathlib.Path:
    """OpenCode's own settings for this user, on every system (Windows too): ~/.config/opencode/opencode.json.
    OpenCode 2 reads opencode.json and opencode.jsonc there and merges them; opencode.json wins where both set a
    value (tested 2026-11-29), so this file is the one to write."""
    base = os.environ.get("XDG_CONFIG_HOME") or str(pathlib.Path.home() / ".config")
    return pathlib.Path(base) / "opencode" / "opencode.json"


def set_global_update(log=print) -> bool:
    """Switch on OpenCode's own automatic update ("update": "auto"; OpenCode 2 reads this setting only from the
    global settings, a project's value is ignored). Keeps every other setting of the student's. A file that is not
    plain JSON (comments) or not an object is never overwritten: a note is logged instead. True when the setting is on."""
    target = global_opencode_config()
    doc: dict = {}
    if target.is_file():
        raw = target.read_text(encoding="utf-8-sig", errors="replace")
        try:
            doc = json.loads(raw) if raw.strip() else {}
        except ValueError:
            log(f"note: {target} is not plain JSON (comments?); left as it is. To switch on OpenCode's automatic "
                'update, add  "update": "auto"  there')
            return False
        if not isinstance(doc, dict):
            log(f"note: {target} does not hold JSON settings; left as it is")
            return False
        if doc.get("update") == "auto":
            return True
        if "update" in doc:
            log(f"note: OpenCode's update setting was {doc['update']!r}; the course sets it to \"auto\"")
    doc["update"] = "auto"
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        tmp = target.with_name(target.name + ".ms-tmp")
        tmp.write_text(opencode_json(doc), encoding="utf-8", newline="\n")
        os.replace(tmp, target)
    except OSError as e:
        log(f"note: could not switch on OpenCode's automatic update in {target} ({e})")
        return False
    return True


def clear_global_update(log=print) -> bool:
    """Remove "update" from the student's global OpenCode settings, keeping every other setting: OpenCode before 1.19
    refuses the whole file with it ("Configuration is invalid ... Unrecognized key: update", 1.18.x, d-62f48e), and
    then every OpenCode command fails. A file that is not plain JSON is left as it is, with a note when it names the
    setting. True when the file no longer holds the setting."""
    target = global_opencode_config()
    if not target.is_file():
        return True
    raw = target.read_text(encoding="utf-8-sig", errors="replace")
    try:
        doc = json.loads(raw) if raw.strip() else {}
    except ValueError:
        if re.search(r'"update"\s*:', raw):
            log(f'note: {target} is not plain JSON and holds "update", which this OpenCode refuses; remove that line')
            return False
        return True
    if not isinstance(doc, dict) or "update" not in doc:
        return True
    del doc["update"]
    try:
        tmp = target.with_name(target.name + ".ms-tmp")
        tmp.write_text(opencode_json(doc), encoding="utf-8", newline="\n")
        os.replace(tmp, target)
    except OSError as e:
        log(f'note: could not remove "update" from {target} ({e}); this OpenCode refuses that file')
        return False
    log(f'note: removed "update" from {target}: OpenCode on this computer is older than 1.19 and refuses it')
    return True


def opencode_json(doc: dict) -> str:
    """OpenCode settings as text. Letters outside English stay as they are (ensure_ascii=False): OpenCode fills in
    "{file:...}" and "{env:...}" in the raw text before it reads the JSON, so an escaped user name (C:/Users/\\u6bb5...)
    names a folder that does not exist, and every OpenCode command stops with "bad file reference" (production report
    2026-11-30, a Windows account with a Chinese name: AI step, report step, model list and MCP list all failed).
    Also the student's own global settings keep their own names that way when the course switches on updates."""
    return json.dumps(doc, indent=2, ensure_ascii=False) + "\n"


def key_path(pid: str) -> pathlib.Path:
    return KEY_DIR / f"{pid}.key"


# ----------------------------------------------------------------------------- config
def openrouter_free_list(course: pathlib.Path, key_ref: str, log=print) -> dict[str, dict]:
    """OpenRouter's free models for the course settings, from the first source that answers:
    1. OpenRouter's public model list (name AND price checked, with each model's limits);
    2. OpenCode's own catalogue (names ending ":free"), listed outside the course folder (an older list there must not
       hide newly free models) but in a folder whose settings name the key: without it a fresh computer has no
       OpenRouter at all and the list came out empty (real Codespace, 2026-11-13; developer machines passed only
       because OpenCode had its own OpenRouter sign-in stored);
    3. the list in the previous opencode.json (slow network, time-out): an empty list would hide every free model."""
    free = openrouter_free_models()
    if free:
        return free
    # ignore_cleanup_errors: on Windows a killed (timed-out) opencode can still hold the folder, and a failed removal
    # must never stop the settings from being written; the folder holds no key, only its path
    with tempfile.TemporaryDirectory(prefix="ms-openrouter-", ignore_cleanup_errors=True) as tmp:
        (pathlib.Path(tmp) / "opencode.json").write_text(opencode_json(
            {"provider": {"openrouter": {"options": {"apiKey": key_ref}}}}), encoding="utf-8")
        listed = list_models("openrouter", pathlib.Path(tmp))
        free = {m.split("/", 1)[1]: free_entry() for m in listed if m.endswith(":free")}
    if free:
        log(f"note: OpenRouter's model list could not be read; took {len(free)} free models from OpenCode's catalogue")
        return free
    try:
        old = json.loads((course / "opencode.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        old = {}
    try:
        # an entry an older setup wrote without limits ({}), or a damaged one, gets the tools capability (d-1716fb)
        free = {k: v if isinstance(v.get("capabilities"), dict) and v["capabilities"].get("tools") is True
                else free_entry()
                for k, v in old["providers"][OPENROUTER_FREE_ID]["models"].items()
                if k.endswith(":free") and isinstance(v, dict)}
    except (KeyError, TypeError, AttributeError):
        try:
            free = {m: free_entry() for m in old["provider"]["openrouter"]["whitelist"]
                    if isinstance(m, str) and m.endswith(":free")}
        except (KeyError, TypeError):
            free = {}
    log(f"note: OpenRouter's free models could not be listed now; kept {len(free)} from the previous settings"
        + dead_proxy_note())
    if not free:
        log("WARNING: no OpenRouter free models found; OpenRouter stays hidden until the next run of the setup")
    return free


def previous_free_model(course: pathlib.Path, listed: list[str]) -> str | None:
    """The model of the course's previous settings (it answered when they were written), when it is still one to use:
    an OpenCode free model, not EU-unavailable or withdrawn, and listed by OpenCode now (when OpenCode listed any)."""
    try:
        m = json.loads((course / "opencode.json").read_text(encoding="utf-8")).get("model")
    except (OSError, ValueError, AttributeError):
        return None
    if not isinstance(m, str) or not m.startswith("opencode/") or not m.endswith("-free"):
        return None
    if skipped_model(m) or (listed and m not in listed):
        return None
    return m


def mcp_switched_on(course: pathlib.Path) -> set[str]:
    """The course's MCP tools the student switched on in opencode.json, as MCP-TOOLS.txt says to: a re-run of the setup
    writes that file again and must not switch them off."""
    try:
        mcp = json.loads((course / "opencode.json").read_text(encoding="utf-8-sig"))["mcp"]
        return {n for n in MCP_SERVERS if isinstance(mcp.get(n), dict) and mcp[n].get("enabled") is True}
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return set()


def write_config(course: pathlib.Path, log=print) -> pathlib.Path:
    course.mkdir(parents=True, exist_ok=True)
    # the default is a free model that answered just now, not merely one OpenCode lists: a listed model can already be
    # gone from OpenCode's server (glm-5.3-flash-free, our first choice, 2026-11-29)
    default, free = free_model(log)
    if default is None:
        # never a model that did not answer: the course list's first choice may be withdrawn by now (d-5392e7). The
        # model of the previous settings answered when they were written; without one OpenCode picks its own default
        default = previous_free_model(course, free)
        log(f"note: no free model answered the test now; "
            + (f"kept {default} from the previous settings" if default else "no model is set (OpenCode picks one)")
            + f" (the check tries again){dead_proxy_note()}")
    elif default != DEFAULT_MODEL_PREFERENCE[0]:
        log(f"note: using {default} (it answered the test; models before it in the course's list did not)")
    switched_on = mcp_switched_on(course)
    cfg: dict = {"$schema": "https://opencode.ai/config.json"}
    if default:
        # the helper model OpenCode uses for titles and summaries: the same free model, never one picked by itself
        cfg.update(model=default, small_model=default)
    cfg.update({
        "instructions": ["AGENTS.md"],
        "share": "disabled",
        "permission": {"bash": dict(BASH_RULES)},
        # no "autoupdate": OpenCode updates itself (owner decision 2026-11-29); OpenCode 2 reads that setting only from
        # the student's global settings, see set_global_update
        "mcp": {name: {"type": "local", "command": cmd, "enabled": name in switched_on}
                for name, (cmd, _desc) in MCP_SERVERS.items()},
    })
    providers = {}
    guard = money_guard(None, {})
    for pid, _name, _url, _hints in PROVIDERS:
        if key_path(pid).is_file() and key_path(pid).stat().st_size > 0:
            ref = "{file:" + key_path(pid).as_posix() + "}"
            if pid == "openrouter":
                # OpenCode shows only OpenRouter's free models (363 -> 12 on 2026-11-10); a paid OpenRouter model then
                # cannot even be chosen, also by a student who has bought credits
                own = guard.get("providers", {})
                guard = money_guard(ref, openrouter_free_list(course, ref, log))
                providers[pid] = guard.pop("provider")["openrouter"]
                guard["providers"] = {**own, **guard.get("providers", {})}
            elif pid in FREE_MODELS and pid in PROVIDER_API:
                if not provider_api(pid):
                    log(f"note: {_name} is left out: its key is saved but not your account's Account ID. Run the key "
                        f"step again ({keys_command()}) and paste both")
                    continue
                # only the provider's free models, as for OpenRouter (d-1716fb)
                providers[pid], guard.setdefault("providers", {})[f"{pid}-free"] = free_provider(pid, ref)
    kilo = kilo_provider()
    if kilo:
        guard.setdefault("providers", {})[KILO_ID] = kilo
    if not guard.get("providers"):
        guard.pop("providers", None)
    if providers:
        cfg["provider"] = providers
    # "policies" always (a sign-in made in OpenCode itself is switched off too), "providers" with a key. OpenCode
    # before 1.19 refuses a settings file with either (oc_refuses_new_keys), so it gets only the whitelist above.
    if oc_refuses_new_keys():
        guard.pop("policies", None)
        guard.pop("providers", None)
    cfg.update(guard)
    # GitHub Copilot is switched off: OpenCode 1.x offers it from the GITHUB_TOKEN every Codespace has, and its server
    # shows that token in Copilot's key field (/config/providers; 1.19.6 tested 2026-12-03, d-8bf626). The setting
    # removes both; OpenCode 2.4 accepts it without a warning. Not given to OpenCode before 1.19 (untested there).
    # OpenCode 2 also gets the providers that list paid models (v2_disabled_providers, d-d6c1f0).
    if not oc_refuses_new_keys():
        provider_lists(cfg, oc_major())
    target = course / "opencode.json"
    if target.exists():
        shutil.copyfile(target, target.with_suffix(".json.bak"))
    target.write_text(opencode_json(cfg), encoding="utf-8")
    if not oc_refuses_new_keys():   # OpenCode before 1.19 refuses the whole global file because of "update"
        set_global_update(log)
    else:
        # one written earlier (OpenCode 2 installed then, a 1.x first on PATH now) makes every OpenCode command fail
        clear_global_update(log)
        log("note: OpenCode on this computer is older than 1.19, which refuses the automatic-update setting; it is "
            "switched on after the course update installs OpenCode 2")
    (course / "MCP-TOOLS.txt").write_text(
        "MCP tools available in this course ("
        + ("switched OFF unless marked ON" if switched_on else "all switched OFF") + ").\n"
        "To switch one on: open opencode.json, find the tool under \"mcp\", change\n"
        "\"enabled\": false  to  \"enabled\": true, save, and restart OpenCode.\n\n"
        + "\n".join(f"  {n:<11} {'(ON) ' if n in switched_on else ''}{d}" for n, (_c, d) in MCP_SERVERS.items()) + "\n",
        encoding="utf-8")
    log(f"wrote {target} (default model {default or 'not set'}; optional providers: {', '.join(providers) or 'none'})")
    return target


# ----------------------------------------------------------------------------- keys
def save_key(pid: str, key: str, target: pathlib.Path | None = None) -> None:
    target = target or key_path(pid)
    KEY_DIR.mkdir(parents=True, exist_ok=True)
    if IS_WIN:
        target.write_text(key, encoding="utf-8")
        return
    # created private from the first byte (write_text then chmod left a moment with the default permissions)
    os.chmod(KEY_DIR, 0o700)
    fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(key)
    os.chmod(target, 0o600)


def keys_command() -> str:
    return "install-windows.cmd -Keys" if IS_WIN else "bash setup-mac.sh --keys"


def clean_key(raw: str) -> str:
    # a paste can carry spaces, line breaks or a stray control character (Ctrl+V in some Windows consoles)
    return "".join(ch for ch in raw if ch.isprintable() and not ch.isspace())


def ask(prompt: str) -> str:
    # the prompt on its own line: on Windows the setup shows the helper's output line by line, so a prompt
    # without a line end would stay invisible while it waits
    print(prompt, flush=True)
    try:
        return input()
    except EOFError:
        return ""


def headless() -> bool:
    """True when a browser on THIS computer cannot reach a local address (Codespace, SSH, no screen)."""
    if os.environ.get("CODESPACES") or os.environ.get("SSH_CONNECTION"):
        return True
    return sys.platform.startswith("linux") and not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))


OPENROUTER_AUTH = "https://openrouter.ai/auth"
OPENROUTER_EXCHANGE = "https://openrouter.ai/api/v1/auth/keys"


def openrouter_exchange(code: str, verifier: str) -> str:
    import urllib.request
    body = json.dumps({"code": code, "code_verifier": verifier, "code_challenge_method": "S256"}).encode()
    req = urllib.request.Request(OPENROUTER_EXCHANGE, data=body, method="POST",
                                 headers={"Content-Type": "application/json", "User-Agent": "MetaScience-setup"})
    with urllib.request.urlopen(req, timeout=60) as r:
        reply = json.load(r)
    # the key only when the reply holds one: a text without spaces or control characters, never str() of whatever
    # came back (a number or a list was saved as the key, d-a1ee8d)
    key = reply.get("key") if isinstance(reply, dict) else None
    return key if isinstance(key, str) and key.isprintable() and key and not any(c.isspace() for c in key) else ""


def openrouter_connect(wait_s: int = 600) -> str:
    """OpenRouter's official "connect an app" sign-in (OAuth PKCE): the student signs in and presses Allow, and the
    key comes back here by itself. Returns the key, or "" when it did not work (the caller then offers pasting)."""
    import base64, hashlib, secrets, urllib.parse
    verifier = secrets.token_urlsafe(64)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    params = {"code_challenge": challenge, "code_challenge_method": "S256", "key_label": "MetaScience course"}
    code = ""
    if headless():
        # no local address the browser can reach: OpenRouter shows a code to copy instead
        url = OPENROUTER_AUTH + "?" + urllib.parse.urlencode(params)
        print("  1. Open this address in your browser (in a Codespace: Ctrl/Cmd + click it):")
        print(f"     {url}")
        print("  2. Sign in (Google or GitHub is quickest) and press Allow / Authorize.")
        print("  3. OpenRouter shows a code. Copy it and paste it here.")
        code = clean_key(ask("  Code (Enter to skip):"))
    else:
        import http.server
        got: dict = {}

        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):  # noqa: N802
                q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
                if q.get("code"):
                    got["code"] = q["code"][0]
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write("<h2>Done. You can close this tab and go back to the setup window.</h2>".encode())

            def log_message(self, *a):
                pass

        srv = http.server.HTTPServer(("127.0.0.1", 0), H)
        srv.timeout = 1
        params["callback_url"] = f"http://localhost:{srv.server_port}/callback"
        url = OPENROUTER_AUTH + "?" + urllib.parse.urlencode(params)
        print("  A browser page opens. Sign in (Google or GitHub is quickest) and press Allow / Authorize.")
        print(f"  If no page opens, copy this address into your browser:\n     {url}")
        try:
            webbrowser.open(url)
        except Exception:
            pass
        import time
        end = time.monotonic() + wait_s
        print(f"  Waiting for you to press Allow (up to {wait_s // 60} minutes)...", flush=True)
        while "code" not in got and time.monotonic() < end:
            srv.handle_request()
        srv.server_close()
        code = got.get("code", "")
    if not code:
        return ""
    try:
        return openrouter_exchange(code, verifier)
    except Exception as e:
        print(f"  OpenRouter did not hand over the key ({e}).")
        return ""


def key_wizard(course: pathlib.Path) -> None:
    print("\nOpenCode already works with its built-in free models (no account needed), but they are sometimes busy")
    print("or refuse a network. A free OpenRouter account is the backup: no payment, about 2 minutes.")
    print("Money: never enter a card or buy credits on these sites. A free account without a card cannot be charged;")
    print('a "$0.00" or a dollar price on their pages is normal. If you already pay for one of them, use a separate')
    print("free account. OpenCode will show only OpenRouter's free models.\n")
    KEY_DIR.mkdir(parents=True, exist_ok=True)
    have = key_path("openrouter").is_file()
    ans = ask("--- OpenRouter: connect now? " + ("(a key is already saved) [y/N]" if have else "[Y/n]")).strip().lower()
    if (ans in ("y", "yes")) or (not have and ans == ""):
        key = openrouter_connect()
        if not key:
            print("  No key arrived. You can also make one by hand at https://openrouter.ai/keys and paste it.")
            key = clean_key(getpass.getpass("  Paste the OpenRouter key (hidden), or press Enter to skip: "))
        if key:
            save_key("openrouter", key)
            print("  saved the OpenRouter key")
    names = ", ".join(n.split(" (")[0] for p, n, _u, _h in PROVIDERS if p != "openrouter")
    more = ask(f"\nAdd keys for other free services too ({names})? Most students skip this. [y/N]")
    if more.strip().lower() in ("y", "yes"):
        print("For each one a web page opens: 1. sign up with your UNIVERSITY email,  2. create a key,")
        print("3. copy it,  4. paste it here (it stays hidden). Press Enter without pasting to skip a service.\n")
        for pid, name, url, _hints in PROVIDERS:
            if pid == "openrouter":
                continue
            have = key_path(pid).is_file()
            print(f"--- {name}: {url}" + ("   (a key is already saved; Enter keeps it)" if have else ""))
            try:
                webbrowser.open(url)
            except Exception:
                pass
            key = clean_key(getpass.getpass(f"Paste the {name} key, then press Enter: "))
            if key:
                save_key(pid, key)
                print(f"    saved {name} key")
            if pid in ACCOUNT_PROVIDERS and (key or (have and not account_of(pid))):
                # the address holds the account: Cloudflare shows the Account ID beside "Create a Workers AI API Token"
                for _ in range(3):
                    raw = ask(f"    Paste your {name} Account ID (32 letters and digits, on the same page), "
                              "or press Enter to skip:")
                    if not raw.strip() or save_account(pid, raw):
                        break
                    print("    That is not an Account ID (it has 32 letters a-f and digits 0-9). Try again.")
                print(f"    saved {name} Account ID" if account_of(pid) else
                      f"    no Account ID: {name} stays off until you add it ({keys_command()})")
    write_config(course)


# ----------------------------------------------------------------------------- AI skills (article-finder, consult)
# Optional AI skills from their public releases, each pinned: this version's file and the SHA-256 published in that
# release's SHA256SUMS. A download that does not match is never unpacked or installed. A newer skill comes only with a
# new version of this pack. Each is installed by its own installer, which copies it into the AI assistants' skill
# folders and never overwrites a different skill of the same name.
SKILL_MAX_BYTES = 20 * 1024 * 1024    # article-finder 1.1.2 is 175 KB, consult 1.2.2 505 KB; anything this big is not it
SKILL_MAX_UNPACKED = 50 * 1024 * 1024   # unpacked they are 0.7 MB in 55 entries and 2 MB in 127
SKILL_MAX_FILES = 2000


class SkillPack:
    """One pinned skill release: name, version and the published SHA-256 of its release file."""

    def __init__(self, name: str, version: str, sha256: str, what: str) -> None:
        self.name, self.version, self.sha256, self.what = name, version, sha256, what
        self.url = (f"https://github.com/giladfeldman/{name}/releases/download/v{version}/"
                    f"{name}-v{version}.tar.gz")
        self.marker = f".{name}-install"   # written by the skill's own installer into the folder it made


# finds legal open-access PDFs of papers by DOI
AF = SkillPack("article-finder", "1.1.2", "709f3d349da0c974cc7cb7d2203048f9089953a19186b09fcae5952cc083651e",
               "finds open-access articles")
# asks another AI model for a second opinion, and checks it really read the work
CONSULT = SkillPack("consult", "1.2.2", "ae7229ed7707079cb40a6ea69fe7513b4150fe1486b2797a3f226a346be612c3",
                    "second opinion from another AI model")
SKILLS = {"articles": AF, "consult": CONSULT}   # setup part -> skill
AF_VERSION, AF_URL, AF_SHA256, AF_NAME, AF_MARKER = AF.version, AF.url, AF.sha256, AF.name, AF.marker
AF_MAX_BYTES = SKILL_MAX_BYTES
# An open-access article (PLOS Medicine) the course check asks article-finder for.
AF_TEST_DOI = "10.1371/journal.pmed.0020124"


def skill_dirs(name: str, home: pathlib.Path | None = None) -> list[pathlib.Path]:
    """Where a skill's installer puts it (its install.ps1/install.sh): Claude Code, Codex, OpenCode.
    OpenCode also reads the first two, so with Claude Code or Codex chosen it uses that copy."""
    h = home or pathlib.Path.home()
    return [h / ".claude" / "skills" / name, h / ".agents" / "skills" / name,
            h / ".config" / "opencode" / "skills" / name]


def skill_installed(pack: SkillPack, home: pathlib.Path | None = None) -> pathlib.Path | None:
    """The first skill folder that the skill's own installer made (its marker file), or None."""
    for d in skill_dirs(pack.name, home):
        if (d / "SKILL.md").is_file() and (d / pack.marker).is_file():
            return d
    return None


def af_skill_dirs(home: pathlib.Path | None = None) -> list[pathlib.Path]:
    return skill_dirs(AF.name, home)


def af_installed(home: pathlib.Path | None = None) -> pathlib.Path | None:
    return skill_installed(AF, home)


def af_download(dest: pathlib.Path, url: str = AF_URL, sha256: str = AF_SHA256,
                timeout: int = 120, tries: int = 3) -> tuple[bool, str]:
    """Download a release file to dest and check its SHA-256, up to `tries` times: a connection cut part-way gives an
    error or a file that is too short, and both are worth another try (d-74631c). (ok, why-not)."""
    import time
    for n in range(1, tries + 1):
        ok, why = _af_download_once(dest, url, sha256, timeout)
        if ok or n == tries:
            return ok, why
        time.sleep(2 * n)
    return False, "not tried"


def _af_download_once(dest: pathlib.Path, url: str = AF_URL, sha256: str = AF_SHA256,
                      timeout: int = 120) -> tuple[bool, str]:
    """One try: download a release file to dest and check its SHA-256. (ok, why-not). A mismatch removes the file."""
    import hashlib
    import urllib.request
    h = hashlib.sha256()
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "MetaScience-setup"})
        with urllib.request.urlopen(req, timeout=timeout) as r, open(dest, "wb") as f:
            size = 0
            while True:
                block = r.read(65536)
                if not block:
                    break
                size += len(block)
                if size > SKILL_MAX_BYTES:
                    raise ValueError(f"the download is larger than {SKILL_MAX_BYTES} bytes")
                h.update(block)
                f.write(block)
    except Exception as e:   # noqa: BLE001 - any network or disk failure is reported, never raised
        dest.unlink(missing_ok=True)
        return False, f"download failed: {type(e).__name__}: {e}"
    if h.hexdigest() != sha256.lower():
        dest.unlink(missing_ok=True)
        return False, (f"the download does not match its published checksum (got {h.hexdigest()}, expected "
                       f"{sha256}), so it was not installed")
    return True, ""


def af_unpack(archive: pathlib.Path, into: pathlib.Path, name: str = AF_NAME) -> pathlib.Path:
    """Unpack the checked release file into an empty folder; returns the skill's folder inside it.
    Only plain files and folders under <name>/ are accepted (no links, no absolute or '..' paths, no backslash, which
    Windows reads as a folder sign, no name twice), and at most SKILL_MAX_FILES of them and SKILL_MAX_UNPACKED bytes."""
    import tarfile
    with tarfile.open(archive, "r:gz") as tf:
        members, seen, size = [], set(), 0
        for m in tf:   # one at a time: a file that unpacks to far more than a skill is refused before it is read to its end
            parts = pathlib.PurePosixPath(m.name).parts
            if (m.name.startswith("/") or "\\" in m.name or ".." in parts or not parts or parts[0] != name
                    or not (m.isfile() or m.isdir()) or ":" in m.name):
                raise ValueError(f"unexpected entry in the release file: {m.name!r}")
            if m.isfile():
                same = "/".join(parts).lower()   # Windows and Mac folders do not tell A from a
                if same in seen:
                    raise ValueError(f"the release file has this name twice: {m.name!r}")
                seen.add(same)
                size += m.size
            members.append(m)
            if size > SKILL_MAX_UNPACKED or len(members) > SKILL_MAX_FILES:
                raise ValueError("the release file unpacks to more than a skill holds")
        if hasattr(tarfile, "data_filter"):
            tf.extractall(into, members=members, filter="data")
        else:   # Python before 3.12 (3.10.12/3.11.4 have the filter too); every entry was checked above
            tf.extractall(into, members=members)
    src = into / name
    if not (src / "SKILL.md").is_file():
        raise ValueError(f"the release file has no {name}/SKILL.md")
    return src


def af_installer_cmd(src: pathlib.Path, agents: list[str]) -> list[str]:
    """The skill's own installer (copies the skill, never overwrites a different skill of that name)."""
    if IS_WIN:
        return ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(src / "install.ps1"),
                "-Agents", ",".join(agents)]
    return ["bash", str(src / "install.sh"), "--agents", ",".join(agents)]


def skill_copy_of(pack: SkillPack, src: pathlib.Path, home: pathlib.Path | None = None) -> pathlib.Path | None:
    """The first skill folder with the installer's marker and the very scripts of this release (src), or None: an older
    copy has the marker too."""
    want = [f.relative_to(src) for f in (src / "scripts").rglob("*") if f.is_file() and "__pycache__" not in f.parts]
    for d in skill_dirs(pack.name, home):
        try:
            if ((d / "SKILL.md").is_file() and (d / pack.marker).is_file()
                    and all((d / f).read_bytes() == (src / f).read_bytes() for f in want)):
                return d
        except OSError:
            pass
    return None


def install_skill(pack: SkillPack, agents: list[str], log=print, url: str | None = None,
                  sha256: str | None = None, home: pathlib.Path | None = None) -> int:
    """Download (pinned, checksum checked), unpack and install a skill for these agents.
    Exit: 0 installed or already up to date; 1 failed; 3 left alone (a different skill of that name is there);
    4 installed, but the Python it runs on was not found (consult's installer exit 3)."""
    url, sha256 = url or pack.url, sha256 or pack.sha256
    agents = [a for a in agents if a in ("opencode", "claude", "codex")] or ["opencode"]
    with tempfile.TemporaryDirectory(prefix=f"ms-{pack.name}-", ignore_cleanup_errors=True) as tmp:
        t = pathlib.Path(tmp)
        archive = t / f"{pack.name}-v{pack.version}.tar.gz"
        ok, why = af_download(archive, url, sha256)
        if not ok:
            log(f"  {pack.name} {pack.version}: {why}")
            return 1
        log(f"  {pack.name} {pack.version}: downloaded, checksum matches the published one")
        try:
            src = af_unpack(archive, t / "x", pack.name)
        except Exception as e:   # noqa: BLE001 - a damaged or unexpected file is reported, never installed
            log(f"  {pack.name}: not installed: {e}")
            return 1
        code, out = sh(af_installer_cmd(src, agents), timeout=300)
        for line in out.strip().splitlines():
            log(f"    {line}")
        there = skill_copy_of(pack, src, home)   # looked at, not taken from the installer's word
        if code == 0 and there:
            return 0
        if code == 0:
            log(f"  {pack.name}: its installer reported success, but version {pack.version} is not in its folder")
            return 1
        if re.search(rf"^[^:\n]+: NOT INSTALLED\. .*is a different skill called {re.escape(pack.name)}\b", out, re.M):
            log(f"  {pack.name}: a different skill called {pack.name} is already there; it was left as it is.")
            return 3
        if pack is CONSULT and code == 3 and there:
            log(f"  {pack.name}: installed, but Python 3.9 or newer was not found; it runs on Python")
            return 4
        log(f"  {pack.name}: its installer stopped (exit {code})")
        return 1


def install_article_finder(agents: list[str], log=print, url: str = AF_URL, sha256: str = AF_SHA256) -> int:
    return install_skill(AF, agents, log, url, sha256)


def skill_missing_row(pack: SkillPack, home: pathlib.Path | None = None, parts: tuple[str, ...] = ()) -> tuple[str, str]:
    """The check's row when the setup's own copy is not there. A different skill of the same name in a folder the setup
    would use, which it leaves as it is, is a warning as in the setup: running the setup again would not change it.
    One in the folder of an assistant that was not chosen does not stop the setup, so then it is a FAIL."""
    claude, codex, opencode = skill_dirs(pack.name, home)
    used = [opencode] + [d for d, part in ((claude, "claude"), (codex, "codex")) if part in parts]
    if any((d / "SKILL.md").is_file() for d in used):
        return "WARN", f"a different skill called {pack.name} is already there; it was left as it is"
    return "FAIL", "not installed; run the setup again"


def consult_check_row(record, home: pathlib.Path | None = None, parts: tuple[str, ...] = ()) -> tuple[str, str]:
    """The check's consult row: the installed engine starts and names its version. It asks no model (a model call
    would need the student's consent, which consult asks for the first time it would send anything)."""
    d = skill_installed(CONSULT, home)
    if d is None:
        return skill_missing_row(CONSULT, home, parts)
    # uv brings the Python it runs on (consult needs only Python's own library), like the setup's own helper
    code, out = sh(["uv", "run", "--no-project", "--quiet", "--python", "3.12", "python",
                    str(d / "scripts" / "consult.py"), "--version"], timeout=120)
    record("consult --version", code, out)
    # a line of its own: uv may put a warning before it
    if code == 0 and f"consult {CONSULT.version}" in [line.strip() for line in out.splitlines()]:
        return "OK", f"version {CONSULT.version} starts; it asks another AI model only when you ask for a second opinion"
    return "FAIL", "it did not start; see log"


def af_check_row(out_dir: pathlib.Path, record, home: pathlib.Path | None = None,
                 parts: tuple[str, ...] = ()) -> tuple[str, str]:
    """The check's article-finder row: ask the installed skill for one open-access article (status, detail)."""
    d = af_installed(home)
    if d is None:
        return skill_missing_row(AF, home, parts)
    target = out_dir / "article-finder-test"
    library = target / "library"   # an empty library of its own: a copy kept earlier must not stand in for a download
    library.mkdir(parents=True, exist_ok=True)
    script = str(d / "scripts" / "find_pdf.py")
    saved = os.environ.get("ARTICLE_REPOSITORY")
    os.environ["ARTICLE_REPOSITORY"] = str(library)
    try:
        # uv reads the script's own list of what it needs (pypdf), so it never touches the course's Python environment
        code, out = sh(["uv", "run", "--quiet", script, AF_TEST_DOI, "--output", str(target), "--no-zotero",
                        "--no-log"], timeout=300)
    finally:
        if saved is None:
            os.environ.pop("ARTICLE_REPOSITORY", None)
        else:
            os.environ["ARTICLE_REPOSITORY"] = saved
    record(f"article-finder {AF_TEST_DOI}", code, out)
    status = ""
    for at in [i for i, ch in enumerate(out) if ch == "{"]:   # the answer, also with braces in the log lines around it
        try:
            doc, _end = json.JSONDecoder().raw_decode(out, at)
        except ValueError:
            continue
        if isinstance(doc, dict) and isinstance(doc.get("status"), str):
            status = doc["status"]
            break
    if code == 0 and status in ("found", "found_unverified"):
        return "OK", "found an open-access test article" + (" (not verified)" if status == "found_unverified" else "")
    if code == 2 and "no email address configured" in out.lower():
        return "OK", "installed; the first time you use it, the AI asks for your email address"
    if code in (1, 3, 124):
        return "WARN", "installed, but the article services did not answer now; try again later (see log)"
    return "FAIL", "it did not run; see log"


# ----------------------------------------------------------------------------- check
class Table:
    def __init__(self) -> None:
        self.rows: list[tuple[str, str, str]] = []

    def add(self, status: str, item: str, detail: str = "") -> None:
        self.rows.append((status, item, detail))
        mark = {"OK": "OK  ", "WARN": "WARN", "FAIL": "FAIL", "SKIP": "SKIP"}[status]
        print(f"  {mark}  {item:<22} {detail}", flush=True)

    @property
    def failed(self) -> int:
        return sum(1 for s, _i, _d in self.rows if s == "FAIL")


# Parts a student may leave out (setup -Components / --components); the AI assistant, Git and uv are always installed.
PARTS = ("r", "rstudio", "quarto", "python", "node", "vscode")
# optional extras (owner request 2026-11-16): checked only when chosen
EXTRA_PARTS = ("web", "codex", "claude", "articles", "vibe", "consult")
EXTRA_TOOLS = (("gh", "web"), ("vercel", "web"), ("neonctl", "web"), ("railway", "web"),
               ("codex", "codex"), ("claude", "claude"), ("vibe", "vibe"))
# what a check without --parts covers: the parts of every setup before VS Code was added (2026-11-16)
DEFAULT_PARTS = ("r", "rstudio", "quarto", "python", "node")
PART_NAMES = {"r": "R", "quarto": "Quarto", "python": "Python course packages", "node": "Node.js", "vscode": "VS Code"}
# the VS Code add-ons the setup adds or updates, with the version this release was tested with (setup-windows.ps1
# $CodeExtensions/$CodeMinVersions, setup-mac.sh CODE_EXTENSIONS/code_min); the R add-on only with the R part
CODE_EXTENSIONS = {"sst-dev.opencode": ("OpenCode", (1, 0, 0)), "ms-python.python": ("Python", (2026, 10, 0)),
                   "reditorsupport.r": ("R", (3, 4, 0))}


def course_addon_log(listing: str) -> str:
    """The add-on listing as it goes into the log, which may be sent to the teacher: the course's add-ons only, the
    student's own add-ons as a count."""
    lines = [ln.strip() for ln in listing.splitlines() if ln.strip()]
    ours = [ln for ln in lines if ln.lower().split("@")[0] in CODE_EXTENSIONS]
    return "\n".join(ours + [f"(+ {len(lines) - len(ours)} other add-ons, not listed)"])


VSCODE_NAME = re.compile(r"^Visual Studio Code( - Insiders)? \d+\.\d+")


def vscode_cli() -> tuple[str | None, list[str]]:
    """VS Code's own code command, and what each rejected candidate said. A "code" on PATH can belong to another editor
    built from VS Code (Cursor's /usr/local/bin/code, production 2026-11-19): its --version and add-on list are that
    editor's. So, as in the setups (setup-mac.sh code_cli, setup-windows.ps1 Code-Cli), a candidate counts only when its
    --help starts with VS Code's own name; then VS Code's standard places are tried."""
    if IS_WIN:
        local = os.environ.get("LOCALAPPDATA", "")
        extra = [os.path.join(local, "Programs", "Microsoft VS Code", "bin", "code.cmd"),
                 os.path.join(os.environ.get("ProgramFiles", r"C:\Program Files"), "Microsoft VS Code", "bin", "code.cmd")]
    else:
        extra = [os.path.join(d, "Visual Studio Code.app", "Contents", "Resources", "app", "bin", "code")
                 for d in ("/Applications", os.path.expanduser("~/Applications"))]
    seen, rejected = set(), []
    for c in [shutil.which("code"), *extra]:
        if not c or c in seen or not os.path.isfile(c):
            continue
        seen.add(c)
        code, out = sh([c, "--help"], timeout=60)
        first = out.strip().splitlines()[0].strip() if out.strip() else ""
        if code == 0 and VSCODE_NAME.match(first):
            return c, rejected
        rejected.append(f"{c} (its --help starts '{first[:40]}')")
    return None, rejected


def code_addon_rows(listing: str, parts: tuple[str, ...]) -> tuple[list[str], list[str]]:
    """From "code --list-extensions --show-versions": the wanted add-ons missing, and those older than tested."""
    have = {}
    for line in listing.splitlines():
        ident, _, ver = line.strip().lower().partition("@")
        have[ident] = ver
    missing, old = [], []
    for ident, (_name, need) in CODE_EXTENSIONS.items():
        if ident == "reditorsupport.r" and "r" not in parts:
            continue
        if ident not in have:
            missing.append(ident)
            continue
        m = re.match(r"(\d+)\.(\d+)\.(\d+)", have[ident])
        if m and tuple(int(x) for x in m.groups()) < need:
            old.append(f"{ident} {have[ident]} (tested: {'.'.join(map(str, need))})")
    return missing, old


def written_models(course: pathlib.Path, cid: str, record=None) -> list[str]:
    """The models of one of our own providers ("<id>-free", OpenCode 2) as the setup wrote them into the course
    settings. OpenCode 2.4.5 lists those providers in only some listings (2026-12-07: 2 of 6; the key check's 8
    listings all missed Requesty), so the key check takes them from here and then asks the model itself."""
    if not cid.endswith("-free"):
        return []
    try:
        models = json.loads((course / "opencode.json").read_text(encoding="utf-8"))["providers"][cid]["models"]
    except (OSError, ValueError, KeyError, TypeError):
        return []
    out = [f"{cid}/{m}" for m in models] if isinstance(models, dict) else []
    if record and out:
        record(f"models {cid} (from the course settings)", 0, "\n".join(out))
    return out


# OpenCode free models with their own daily count, apart from the count the other free models share per internet
# address (d-01bb85; opencode.ai/docs/zen, read 2026-12-10: "with its own daily request limit. Its provider does not use
# your data for model training"). The key test adds one that OpenCode lists and that answers as the LAST backup, after
# the student's own accounts: on a class network its count is shared too, an own account's is not.
# Muse Ember 1.1 (Meta; 2026-12-22): 6 of 6 course-style tasks right on OpenCode 2.6.5; "not used for model training",
# kept 30 days, "only available in certain regions", free "for a limited time" (opencode.ai/docs/zen). Not tested from
# Europe or Hong Kong, and its older version (crouton-alpha) was refused in Europe: so it is never a first choice
# (free-ai.json), only a backup that answered on the student's own computer. Whether its free use is counted apart from
# the other free models is not documented: if it is not, it refuses too and the switch takes the next backup.
OWN_LIMIT_FREE = {"opencode/subq-savant-1.4-free": "SubQ Savant 1.4 (OpenCode free model with its own daily limit)",
                  "opencode/muse-ember-1.1-free": "Muse Ember 1.1 (OpenCode free model, offered only in some regions)"}
# how many free models of one provider the key test tries before saying the key did not answer (d-ea7e4c)
KEY_MODEL_TRIES = 3


def key_refused(out: str, pid: str, name: str) -> str | None:
    """Why a saved key cannot answer, when the answer is about the key, the account or the network (so another model of
    the same provider will not answer either); None when it may be the model (busy, withdrawn)."""
    low = ANSI.sub("", out).lower()
    keys_cmd = "install-windows.cmd -Keys" if IS_WIN else "bash setup-mac.sh --keys"
    others = ", ".join(n for p, n, _u, _h in PROVIDERS if p != pid)
    if pid == "openrouter" and ("data policy" in low or "no endpoints found" in low):
        return "OpenRouter blocks free models for this account: open https://openrouter.ai/settings/privacy and allow free models"
    if REFUSED_403.search(low) or any(w in low for w in REGION_SAYS):
        # a refused network, not a wrong key (Groq answers 403 to Hong Kong, 401 to a bad key)
        return (f"{name} is not available in your region or on this network (it refused the connection: "
                f"403 Forbidden); use another free service instead ({others}): {keys_cmd}")
    if re.search(r"\b401\b", low) or "invalid" in low or "unauthorized" in low or "user not found" in low:
        return "the key was not accepted; run the key step again and connect or paste a new key"
    if any(w in low for w in NET_FAIL_SAYS):
        # not a busy service: nothing answered. A dead proxy is named (production log 2026-11-30, 127.0.0.1:7890)
        return f"saved but {name} could not be reached" + (
            dead_proxy_note() or "; check the internet connection, VPN or proxy, then run the check again")
    return None


def test_keys(course: pathlib.Path, t: "Table", record) -> list[dict]:
    """Test each saved free key with one short question; write the backup list the course add-on switches to."""
    backups = []   # free models from the student's own accounts that answered: the add-on switches to these
    for pid, name, _url, hints in PROVIDERS:
        if not key_path(pid).is_file():
            continue
        if pid in PROVIDER_API and not provider_api(pid):
            t.add("WARN", f"Key: {name}", f"the key is saved but not the Account ID it needs; run {keys_command()} "
                  "and paste both (optional: the built-in free models still work)")
            continue
        listed = written_models(course, catalog_id(pid), record) or list_models(catalog_id(pid), course, record)
        tries = picks(listed, hints, KEY_MODEL_TRIES)
        if not tries:
            # an optional key never turns the setup red (class 2026-11-09; student report 2026-11-12)
            keys_cmd = "install-windows.cmd -Keys" if IS_WIN else "bash setup-mac.sh --keys"
            why = (f"OpenCode shows no models for it yet; the built-in free models still work. Later, run: {keys_cmd}"
                   if not listed else
                   f"OpenCode lists {len(listed)} models for it but none of the free ones the course uses; see the log")
            t.add("WARN", f"Key: {name}", why)
            continue
        # the next free model when one does not answer: on OpenCode 2 the "<id>-free" providers list the course
        # settings as written, so a withdrawn or busy first choice made a good key look broken (d-ea7e4c)
        silent = asked = 0
        for model in tries:
            asked += 1
            code, out = sh(oc(["run"], ["-m", model, PONG_PROMPT]), cwd=course, timeout=180)
            record(f"key {pid} {model}", code, out)
            why = None if answered_pong(out) else key_refused(out, pid, name)
            if answered_pong(out) or why:
                break   # an answer, or a refusal about the key or the network: another model cannot help
            silent += code == 124
            if silent == 2:
                break   # two models of one service said nothing for 3 minutes each: the service is down, not a model
        # optional keys never turn the setup red: a key that does not answer is a warning (class 2026-11-09)
        if answered_pong(out):
            t.add("OK", f"Key: {name}", f"answered ({model})")
            prov, _, mid = model.partition("/")
            backups.append({"providerID": prov, "modelID": mid, "name": f"{name}: {mid}", "free": True})
        else:
            t.add("WARN", f"Key: {name}", why or (f"saved but did not answer (the service may be busy; "
                                                 f"{asked} free model(s) tried); see the log"))

    own_listed = None
    for m, label in OWN_LIMIT_FREE.items():
        if skipped_model(m):
            continue
        if own_listed is None:
            own_listed = list_models("opencode", course, record)
        if m not in own_listed:
            continue
        code, out = sh(oc(["run"], ["-m", m, PONG_PROMPT]), cwd=course, timeout=180)
        record(f"own-limit {m}", code, out)
        if answered_pong(out):
            prov, _, mid = m.partition("/")
            backups.append({"providerID": prov, "modelID": mid, "name": label, "free": True, "own_limit": True})

    # Kilo's free gateway, the very last backup: only when the course settings have it (kilo_provider)
    kilo = f"{KILO_ID}/{KILO_MODEL}"
    if kilo in written_models(course, KILO_ID, record):
        code, out = sh(oc(["run"], ["-m", kilo, PONG_PROMPT]), cwd=course, timeout=180)
        record(f"keyless {kilo}", code, out)
        if answered_pong(out):
            backups.append({"providerID": KILO_ID, "modelID": KILO_MODEL, "name": KILO_LABEL, "free": True,
                            "shared": True})

    try:   # written every check, so a key that stopped working (or was removed) leaves the list
        FALLBACK_FILE.parent.mkdir(parents=True, exist_ok=True)
        FALLBACK_FILE.write_text(json.dumps(backups, indent=1), encoding="utf-8")
    except OSError as e:
        record("write backup list", 1, str(e))
    if any(not b.get("own_limit") and not b.get("shared") for b in backups):   # an own account: not shared with the class
        t.add("OK", "Automatic AI switch", f"when the built-in free models are used up: {backups[0]['name']}"
              + (f" (+{len(backups) - 1} more)" if len(backups) > 1 else ""))
    else:
        keys_cmd = "install-windows.cmd -Keys" if IS_WIN else "bash setup-mac.sh --keys"
        t.add("WARN" if os.environ.get("CODESPACES") else "OK", "Automatic AI switch",
              "no free backup account connected; in a Codespace connect one (start page, or " + keys_cmd + ")"
              if os.environ.get("CODESPACES") else "no backup account (optional; add one with " + keys_cmd + ")")
    if any(b.get("shared") for b in backups):   # plain words, at setup: the student hears it before any chat switches
        t.add("OK", "Last-resort AI backup", "Kilo free gateway, no account: shared by everyone on this internet "
              "connection (200 requests an hour); it may keep what you send, so share nothing personal there")
    return backups


# The setup never upgrades a tool that is already on the computer, so an old one is kept as it is (d-f160b5).
# The oldest version that does what the course needs, and what fails below it. Sources (2026-11-13):
#   git 2.34: OpenCode 1.19 saves its undo snapshots with "git add --sparse" (Git release notes 2.34.0)
#   node 20: the browser tool (@playwright/mcp) needs Node 20 or newer (its npm "engines" field)
#   uv 0.3: "uv sync" / "uv run" for the course folder left preview in uv 0.3.0 (uv changelog)
#   Rscript 4.5: the course R packages no longer come ready-built for older R (d-872f0e)
#   quarto 1.0: Quarto 1.0.38 and 1.3.450 both rendered the check report (tested 2026-11-13); 1.0 was the first release
#   code 1.101: the R add-on 3.4.0 needs VS Code 1.101, the Python add-on 1.95, the OpenCode add-on 1.94 (their
#     "engines" fields, 2026-11-16); an older VS Code gets older add-ons (VS Code 1.95 got the R add-on 2.8.8, tested)
MIN_VERSIONS = {
    "git": ((2, 34), "OpenCode cannot save undo points of your files"),
    "node": ((20,), "the browser tool will not start"),
    "uv": ((0, 3), "the course Python environment may not build"),
    "Rscript": ((4, 5), "the course R packages will not install"),
    "quarto": ((1, 0), "reports may not render"),
    "code": ((1, 101), "the course's VS Code add-ons will not be the tested versions"),
}


def too_old(tool: str, first_line: str) -> str:
    """The reason a found tool is too old for the course, or "" (unknown version or tool: never a warning)."""
    if tool not in MIN_VERSIONS:
        return ""
    m = re.search(r"(\d+)\.(\d+)(?:\.(\d+))?", first_line)
    if not m:
        return ""
    have = tuple(int(x) for x in m.groups() if x is not None)
    need, what = MIN_VERSIONS[tool]
    if have[:len(need)] >= need:
        return ""
    want = ".".join(str(x) for x in need)
    return f"version {m.group(0)} is older than {want}: {what}. Update it, or uninstall it and run the setup again"


def update_cmd() -> str:
    return "install-windows.cmd -Update" if IS_WIN else "bash setup-mac.sh --update"


# What OpenCode or its server says, and the one plain fix for it (first match wins; texts are matched in lower case).
# OpenCode's server refuses free models for OpenCode 1.x (2026-11-29); OpenCode 2 says "Model unavailable: <id>" for a
# withdrawn model and "Upstream request failed: Model is unavailable." when the server has none (both seen 2026-11-29).
TOO_OLD = ("no longer supports free models", "or newer is required", "update to the latest version")
WITHDRAWN_SAYS = ("model is unavailable", "model unavailable", "model not found", "modelnotfound")
# An older chat is not refused as such: OpenCode 2.4.4 continued a 1.x chat, and a chat whose model is gone said
# "Error: Model unavailable: <provider>/<model>", the same words as a withdrawn model (local probe 2026-12-03), so the
# withdrawn fix below also says to start a new chat.
REGION_SAYS = ("region", "country", "not available in your", "unsupported location", "location is not supported",
               "session's location", "in this location")


def dead_env_proxy(timeout: float = 4.0) -> tuple[str, str] | None:
    """(variable, address) of a proxy variable that OpenCode follows but where nothing answers, else None.
    OpenCode (Bun) follows HTTPS_PROXY/HTTP_PROXY; the setups' own site checks on Windows do not (PowerShell ignores
    them), so a VPN app that is switched off showed every site reachable while each AI try ended in ECONNREFUSED
    (production 2026-11-30)."""
    import socket
    from urllib.parse import urlsplit
    for name in ("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"):
        url = os.environ.get(name, "").strip()
        if not url:
            continue
        try:
            parts = urlsplit(url if "://" in url else "http://" + url)
            host, port = parts.hostname, parts.port or (443 if parts.scheme == "https" else 80)
        except ValueError:
            continue
        if not host:
            continue
        try:
            socket.create_connection((host, port), timeout=timeout).close()
        except OSError:
            return name.upper(), f"{parts.scheme}://{host}:{port}"
        return None   # the first proxy variable is the one used; it answers
    return None


# what OpenCode (Bun) says when it cannot reach a service at all (no answer, refused, certificate of a filter in between)
NET_FAIL_SAYS = ("enotfound", "econnrefused", "econnreset", "etimedout", "unable to connect", "fetch failed",
                 "self signed certificate", "unable to get local issuer", "err_proxy", "proxy refused")
# a service that answered but refuses this network or region (Groq from Hong Kong: 403 "Forbidden"/"Access denied",
# Globalping 2026-11-30); a wrong key is 401
REFUSED_403 = re.compile(r"\b403\b|forbidden|access denied", re.I)


def dead_proxy_note() -> str:
    """'' or a sentence naming a proxy setting OpenCode follows where nothing answers: every line that would blame a
    service for a failed connection names the proxy instead when there is one (d-7ef3ce)."""
    dead = dead_env_proxy()
    if not dead:
        return ""
    name, url = dead
    fix = ("Start menu > type \"environment variables\" > Edit environment variables for your account > "
           f"{name} > Delete" if IS_WIN else f"remove the line that sets {name} from ~/.zshrc, ~/.zprofile, ~/.bash_profile or ~/.profile")
    return (f"; OpenCode follows the setting {name}={url}, but nothing answers there: start your VPN or proxy "
            f"app, or remove the setting ({fix}), then open a new window and try again")


def upgrade_opencode(record=None) -> str:
    """OpenCode's own upgrade, once, when its server says the installed version is too old for the free models (the
    server can raise its floor above the version the setup installs, and the setup then sees nothing to do:
    d-2c4402). OpenCode 1.x needs --major to reach 2. Returns "now <version>" when the version changed, else why not."""
    global _OC_MAJOR, _OC_MINOR
    _code, before = sh(["opencode", "--version"], timeout=60)
    cmd = ["opencode", "upgrade", *(["--major"] if oc_major() < 2 else [])]
    code, out = sh(cmd, timeout=600)
    if record:
        record("opencode upgrade (too old for the free models)", code, out)
    _OC_MAJOR = _OC_MINOR = None
    _code, after = sh(["opencode", "--version"], timeout=60)
    b, a = (before.strip().splitlines() or [""])[-1], (after.strip().splitlines() or [""])[-1]
    if code == 0 and a and a != b:
        return f"now {a}"
    last = (ANSI.sub("", out).strip().splitlines() or ["no output"])[-1][:120]
    return f"still {b or 'unknown'} ({last})"


def shares_free_count(model: str | None) -> bool:
    """One of OpenCode's free models that share one daily count (None = OpenCode's own default)."""
    return model is None or (model.startswith("opencode/") and model not in OWN_LIMIT_FREE)


def ai_hint(out: str, limited: bool) -> str:
    """The plain fix the check shows when the AI step failed, from the last try's output."""
    low = ANSI.sub("", out).lower()
    if limited:
        keys_cmd = ("install-windows.cmd -Keys" if IS_WIN else "bash setup-mac.sh --keys")
        return ("OpenCode's free models refuse this computer's internet address today (\"Free usage limit "
                "reached\"; common in a Codespace and on busy shared Wi-Fi). Add a free key, then the check "
                f"runs again: {keys_cmd}")
    if any(w in low for w in TOO_OLD):
        return f"OpenCode is too old for the free models: run the course update ({update_cmd()})"
    # before "withdrawn": OpenCode 2 says "Model unavailable: ... is not available in this session's location"
    # for a region refusal, which also contains "model unavailable"
    if any(w in low for w in REGION_SAYS):
        return ("the free models refuse this network or region; try another network or a VPN, "
                "or add a free key with the -Keys option")
    if any(w in low for w in WITHDRAWN_SAYS):
        return (f"this free model was withdrawn; the setup picks another: run the update ({update_cmd()}), "
                "then start a new chat (an older chat keeps the withdrawn model)")
    if "429" in out or "rate limit" in low or "too many" in low:
        return "the free models are busy or rate-limited; try the check again in a few minutes"
    if REFUSED_403.search(low):
        return ("the free models refuse this network or region; try another network or a VPN, "
                "or add a free key with the -Keys option")
    if any(w in low for w in NET_FAIL_SAYS):
        dead = dead_env_proxy()
        if dead:
            name, url = dead
            fix = ("Start menu > type \"environment variables\" > Edit environment variables for your account > "
                   f"{name} > Delete" if IS_WIN else f"remove the line that sets {name} from ~/.zshrc, ~/.zprofile, ~/.bash_profile or ~/.profile")
            return (f"OpenCode follows the setting {name}={url}, but nothing answers there; start your VPN or proxy "
                    f"app, or remove the setting ({fix}), then open a new window and try the check again")
        return ("OpenCode could not reach its AI service; check the internet connection, VPN or proxy, "
                "then try the check again")
    return "see log; try the check again later"


# Whether R's languageserver package (VS Code's R code help) loads, and if not, R's own reason.
LS_PROBE = ("if (!nzchar(system.file(package = 'languageserver'))) cat('NOT INSTALLED') else "
            "cat(tryCatch({ loadNamespace('languageserver'); 'LOADS' }, error = function(e) conditionMessage(e)))")
# languageserver 0.3.22 (CRAN's build for R 4.5 and later) sorts its own file paths in a way R refuses when a folder
# name has letters outside English, such as a Chinese Windows account name (production report 2026-11-30, d-9805b8).
LS_PATH_BUG = "Character encoding must be UTF-8, Latin-1 or bytes"


def languageserver_row(out: str, again: str) -> tuple[str, str, str] | None:
    """The 'R in VS Code' row for LS_PROBE's output; None when the package loads."""
    if "LOADS" in out:
        return None
    if LS_PATH_BUG in out:   # installing again cannot help: say what it is, and that the rest works
        return ("WARN", "R in VS Code", "code help (the languageserver R package) cannot load from a folder with "
                "non-English letters in its name, here your account name; a bug in that package. R, RStudio and "
                "the R add-on otherwise work")
    if "NOT INSTALLED" in out:
        return ("WARN", "R in VS Code", f"the R package languageserver is missing (the R add-on needs it); run {again} again")
    return ("WARN", "R in VS Code", f"the R package languageserver is installed but does not load (see log); run {again} again")


def check(course: pathlib.Path, skip_ai: bool, log_file: pathlib.Path, parts: tuple[str, ...] = PARTS) -> int:
    t = Table()

    def skip(item: str, part: str, what: str = "") -> None:
        t.add("SKIP", item, f"{PART_NAMES[part]}: not chosen in this setup{what}")
    log = open(log_file, "a", encoding="utf-8")

    def record(name: str, code: int, out: str) -> None:
        log.write(f"\n===== {name} (exit {code}) =====\n{out}\n")
        log.flush()

    print("\nReal-task check: an AI extracts four facts from a sample article, then Python checks the")
    print("answer, R re-checks the reported statistic with statcheck, and Quarto renders a report.\n")
    part_of = {"node": "node", "Rscript": "r", "quarto": "quarto"}
    for tool, args in [("git", ["--version"]), ("node", ["--version"]), ("uv", ["--version"]),
                       ("Rscript", ["--version"]), ("quarto", ["--version"]), ("opencode", ["--version"])] \
            + [(tool, ["--version"]) for tool, part in EXTRA_TOOLS if part in parts]:
        if tool in part_of and part_of[tool] not in parts:
            skip(tool, part_of[tool])
            continue
        code, out = sh([tool, *args], timeout=60)
        record(tool, code, out)
        first = out.strip().splitlines()[0] if out.strip() else ""
        if code == 0 and too_old(tool, first):
            t.add("WARN", tool, too_old(tool, first))
        elif code == 0:
            t.add("OK", tool, first[:60])
        elif tool == "node":
            t.add("WARN", tool, "not found (only some MCP tools need it)")
        else:
            t.add("FAIL", tool, "not found or does not start")
            if code == 127:   # record what the search saw, so the log shows WHY it was not found
                entries = os.environ.get("PATH", "").split(os.pathsep)
                record(f"{tool} search details", code,
                       "PATH entries:\n  " + "\n  ".join(entries)
                       + "\nPATHEXT: " + os.environ.get("PATHEXT", ""))

    # OpenCode before 1.19 refuses a global settings file with "update" (d-62f48e): removed here too, so a check on
    # its own repairs it; one that cannot be removed is reported, as every OpenCode step below would fail
    if exe("opencode") and oc_refuses_new_keys():
        notes: list[str] = []
        if not clear_global_update(notes.append):
            t.add("WARN", "OpenCode settings", notes[-1].removeprefix("note: ") if notes else "see log")
        for n in notes:
            record("global OpenCode settings", 0, n)

    if "vscode" not in parts:
        skip("VS Code", "vscode", "" if IS_WIN or sys.platform == "darwin" else " (offered on Windows and Mac)")
    else:
        cli, rejected = vscode_cli()
        code, out = sh([cli, "--version"], timeout=60) if cli else (127, "VS Code's code command not found")
        record(f"code ({cli or 'none'})", code, out + "".join(f"\nnot VS Code's: {r}" for r in rejected))
        first = out.strip().splitlines()[0] if out.strip() else ""
        if code != 0 and rejected:
            t.add("FAIL", "VS Code", "not found: the code command here belongs to another editor, not VS Code; "
                                     f"run {'install-windows.cmd' if IS_WIN else 'bash setup-mac.sh'} again")
        elif code != 0:
            t.add("FAIL", "VS Code", "not found or does not start (its code command)")
        else:
            t.add("WARN" if too_old("code", first) else "OK", "VS Code", too_old("code", first) or first[:60])
            # tests: MS_TEST_CODE_DIR = the scratch add-on folder the setup used
            iso = (["--extensions-dir", os.path.join(os.environ["MS_TEST_CODE_DIR"], "ext"), "--user-data-dir",
                    os.path.join(os.environ["MS_TEST_CODE_DIR"], "data")] if os.environ.get("MS_TEST_CODE_DIR") else [])
            code, out = sh([cli, *iso, "--list-extensions", "--show-versions"], timeout=120)
            record("code --list-extensions (course add-ons only)", code, course_addon_log(out))
            again = "install-windows.cmd" if IS_WIN else "bash setup-mac.sh"
            missing, old = code_addon_rows(out if code == 0 else "", parts)
            names = ", ".join(n for i, (n, _v) in CODE_EXTENSIONS.items() if i != "reditorsupport.r" or "r" in parts)
            if missing:
                t.add("FAIL", "VS Code add-ons", f"missing: {', '.join(missing)}; run {again} again")
            elif old:
                t.add("WARN", "VS Code add-ons", f"older than tested: {', '.join(old)}; update VS Code, then run {again} again")
            else:
                t.add("OK", "VS Code add-ons", names)
            if "r" in parts and "reditorsupport.r" not in missing:
                code, out = sh(["Rscript", "-e", LS_PROBE], timeout=120)
                record("languageserver", code, out)
                row = languageserver_row(out, again)
                if row:
                    t.add(*row)

    c = course / "check"
    out_dir = c / "out"
    out_dir.mkdir(parents=True, exist_ok=True)
    for f in out_dir.glob("*"):
        if f.is_file():
            f.unlink()
    extract = out_dir / "extract.csv"

    def sample_answer() -> None:
        extract.write_text('field,value,quote\n"sample_size","412","412 participants"\n'
                           '"preregistered","yes","preregistered online experiment"\n'
                           '"open_data","yes","Data and analysis code are openly available"\n'
                           '"test_statistic","t(410) = 2.15, p = .032","t(410) = 2.15, p = .032"\n',
                           encoding="utf-8")

    ai_answered = False   # True only when the AI wrote extract.csv itself
    if skip_ai:
        sample_answer()
        t.add("WARN", "AI step", "skipped on request; a ready-made answer was used")
    else:
        msg = "Follow the instructions in the file check/check-task.md exactly."
        # Free models are sometimes busy: try the default model, then the backup, before failing.
        free = list_models("opencode", course)
        try:   # the model the settings chose (it answered when they were written) first, then the course's list
            chosen = json.loads((course / "opencode.json").read_text(encoding="utf-8")).get("model")
        except (OSError, ValueError, AttributeError):
            chosen = None
        cands = free_model_candidates(free)
        # the backups with a daily count of their own come last: they can answer when the shared count is used up
        own = [m for m in cands if m in OWN_LIMIT_FREE and m != chosen]
        tries = ([m for m in [chosen] if m in free] + [m for m in cands if m != chosen and m not in own] or [None])[:2]
        tries.append(tries[0])          # a third try with the first model, after a pause (free models are often briefly busy)
        # a free key the student saved is the way round "Free usage limit reached" (one per provider, after the free models)
        for pid, _name, _url, hints in PROVIDERS:
            if key_path(pid).is_file():
                # our own "<id>-free" providers from the course settings first: OpenCode 2.4.5 leaves them out of
                # most listings (written_models)
                m = pick(written_models(course, catalog_id(pid)) or list_models(catalog_id(pid), course), hints)
                if m:
                    tries.append(m)
        tries += own
        done, out, limited, ran, upgrade = None, "", False, 0, None
        for attempt, model in enumerate(tries, 1):
            if limited and shares_free_count(model):
                continue                # the free models already refused this computer; only saved keys are worth trying
            if attempt == 3 and not limited:
                print("  (the free AI models were busy; trying once more in 30 seconds)", flush=True)
                import time
                time.sleep(30)
            # warnings and errors go into the log, so a hang shows its reason (Codespace 2026-11-09: three silent
            # 420 s time-outs with only the model name printed)
            cmd = oc(["run"], ["--auto", *(["-m", model] if model else []), msg], logs=True)
            # OpenCode does not exit after "Free usage limit reached" (Codespace 2026-11-09: it then waits the full
            # 420 s, three times); stop it as soon as that line appears
            code, out = sh(cmd, cwd=course, timeout=420, stop_on=(FREE_LIMIT,))
            ran += 1
            record(f"opencode run attempt {attempt} ({model})", code, out)
            if FREE_LIMIT in out.lower() and shares_free_count(model):
                limited = True
            if extract.is_file() and extract.stat().st_size > 0:
                done = (attempt, model)
                break
            if upgrade is None and any(w in ANSI.sub("", out).lower() for w in TOO_OLD):
                upgrade = upgrade_opencode(record)
                if upgrade.startswith("now "):
                    tries.insert(attempt, model)   # once more with the same model, on the new OpenCode
        if done:
            ai_answered = True
            note = "" if done[0] == 1 else f" on try {done[0]}"
            if upgrade and upgrade.startswith("now "):
                note += f" (OpenCode was too old for the free models and was upgraded: {upgrade})"
            t.add("OK", "AI step", f"free model {done[1]} read the article and wrote extract.csv{note}")
        elif upgrade:
            t.add("FAIL", "AI step", f"no extract.csv after {ran} {'try' if ran == 1 else 'tries'} (OpenCode is too old "
                  f"for the free models; its own upgrade {'ran' if upgrade.startswith('now ') else 'did not work'}: "
                  f"{upgrade}. Run the course update ({update_cmd()}), then the check again)")
            sample_answer()
        else:
            hint = ai_hint(out, limited)
            t.add("FAIL", "AI step", f"no extract.csv after {ran} {'try' if ran == 1 else 'tries'} ({hint})")
            sample_answer()   # still test Python, R and Quarto, so one AI outage does not hide other problems

    if extract.is_file():
        if "python" in parts:
            code, out = sh(["uv", "run", "--quiet", "python", "check/check.py"], cwd=course, timeout=600)
            record("python check", code, out)
            if code == 124 and (out_dir / "python-ok.txt").is_file():
                code = 0   # the check finished and wrote its marker; only the Python process was slow to exit
            # with no AI answer the ready-made one was checked: the row must not claim the AI's answer was verified
            t.add("OK" if code == 0 else "FAIL", "Python step",
                  ("AI answer verified; course packages load" if ai_answered else
                   "course packages load (checked on a ready-made answer; the AI gave none)")
                  if code == 0 else (out.strip().splitlines() or ["see log"])[-1][:90])
        else:
            skip("Python step", "python", " (the AI answer was not verified)")
        if "r" in parts:
            code, out = sh(["Rscript", "check/check.R"], cwd=course, timeout=300)
            record("R check", code, out)
            t.add("OK" if code == 0 else "FAIL", "R step",
                  "statcheck re-checked the reported t-test" if code == 0 else "see log")
        else:
            skip("R step", "r")
        if "r" in parts and "quarto" in parts:   # the check report runs R code inside Quarto
            code, out = sh(["quarto", "render", "report.qmd", "--quiet"], cwd=c, timeout=300)
            record("quarto render", code, out)
            ok = code == 0 and (c / "report.html").is_file()
            if not ok and code != 124:
                # --quiet also hides Quarto's error: the log of a failed render was empty (production 2026-11-30,
                # "Report step: see log" with nothing to see). Once more, out loud, so the log says why.
                code, out = sh(["quarto", "render", "report.qmd"], cwd=c, timeout=300)
                record("quarto render (again, with its messages)", code, out)
                ok = code == 0 and (c / "report.html").is_file()
            t.add("OK" if ok else "FAIL", "Report step", "Quarto + R rendered check/report.html" if ok else "see log")
        else:
            skip("Report step", "quarto" if "quarto" not in parts else "r", " (the check report needs Quarto and R)")

    test_keys(course, t, record)

    if "articles" in parts:   # the optional AI skill (its own row only when chosen, like the other extras)
        status, detail = af_check_row(out_dir, record, parts=parts)
        t.add(status, "article-finder", detail)
    if "consult" in parts:
        status, detail = consult_check_row(record, parts=parts)
        t.add(status, "consult", detail)

    code, out = sh(oc(["mcp", "list"]), cwd=course, timeout=60)
    record("mcp list", code, out)
    on = sorted(mcp_switched_on(course))
    t.add("OK" if code == 0 else "WARN", "MCP tools", f"{len(MCP_SERVERS)} configured, "
          + (f"switched on: {', '.join(on)}" if on else "all switched off") if code == 0 else "could not list")

    report = course / "setup-report.txt"
    with open(report, "w", encoding="utf-8") as r:
        r.write(f"MetaScience setup {SETUP_VERSION}  {dt.datetime.now():%Y-%m-%d %H:%M}\n")
        r.write(f"{platform.platform()}  {platform.machine()}\n\n")
        for s, i, d in t.rows:
            r.write(f"{s:<5} {i:<22} {d}\n")
    # the same rows, one per line (status TAB item TAB detail), next to the log: the setup reads them for its anonymous
    # result message (setup-windows.ps1 Send-Result, setup-mac.sh send_result); temporary, like the log. Only when
    # the setup asks (MS_RESULT_ROWS, set by a full run that sends a result): a check on its own leaves no file.
    if os.environ.get("MS_RESULT_ROWS"):
        try:
            with open(log_file.with_suffix(".check.tsv"), "w", encoding="utf-8") as r:
                for s, i, d in t.rows:
                    r.write("\t".join(x.replace("\t", " ").replace("\n", " ") for x in (s, i, d)) + "\n")
        except OSError:
            pass
    print()
    if t.failed == 0 and any(s == "SKIP" for s, _i, _d in t.rows):
        print("ALL CHECKS PASSED for the parts you chose. The parts marked SKIP were not installed.")
    elif t.failed == 0:
        print("ALL CHECKS PASSED. Your computer is ready for the course.")
    else:
        print(f"{t.failed} CHECK(S) FAILED. Run the setup again first; it repairs most problems.")
        print(f"If it still fails, show the teacher: {report}")
    print(f"Detailed log: {log_file}")
    return 1 if t.failed else 0


def main() -> int:
    stop_with_us()
    ap = argparse.ArgumentParser()
    ap.add_argument("command", choices=["config", "keys", "check", "backups", "free-model", "article-finder", "consult"])
    ap.add_argument("--course", default=None, help="the course folder (all commands but free-model)")
    ap.add_argument("--skip-ai", action="store_true")
    ap.add_argument("--agents", default="opencode",
                    help="article-finder, consult: the AI assistants to install it for (opencode,claude,codex)")
    ap.add_argument("--log", default=None)
    ap.add_argument("--parts", default=" ".join(DEFAULT_PARTS),
                    help="the optional parts this computer has, separated by spaces or commas "
                         "(default: all but vscode)")
    a = ap.parse_args()
    words = a.parts.replace(",", " ").split()
    parts = tuple(x for x in words if x in PARTS + EXTRA_PARTS)
    unknown = [x for x in words if x not in parts and x != "none"]
    if unknown:
        print(f"  not a part of this setup, left out of the check: {' '.join(unknown)}", file=sys.stderr, flush=True)
    if a.command == "free-model":
        # only the winner's id on stdout (scripts read it); notes go to stderr
        won, _listed = free_model(log=lambda m: print(m, file=sys.stderr, flush=True))
        if won:
            print(won)
        return 0 if won else 1
    if a.command == "article-finder":   # the optional AI skill (setup-windows.ps1 / setup-mac.sh read the exit code)
        return install_article_finder(a.agents.replace(" ", ",").split(","))
    if a.command == "consult":   # the optional AI skill consult, the same way
        return install_skill(CONSULT, a.agents.replace(" ", ",").split(","))
    if not a.course:
        ap.error("--course is required")
    course = pathlib.Path(a.course).expanduser()
    if a.command == "config":
        write_config(course)
        return 0
    if a.command == "keys":
        key_wizard(course)
        return 0
    log_file = pathlib.Path(a.log) if a.log else course / "setup-check.log"
    if a.command == "backups":   # only the key test (the Codespace start page runs this after a new key)
        t = Table()
        with open(log_file, "a", encoding="utf-8") as log:
            def record(name: str, code: int, out: str) -> None:
                log.write(f"\n===== {name} (exit {code}) =====\n{out}\n")
            got = test_keys(course, t, record)
        for st, item, detail in t.rows:
            print(f"{st:<5} {item:<22} {detail}")
        return 0 if got else 1
    return check(course, a.skip_ai, log_file, parts)


if __name__ == "__main__":
    sys.exit(main())
