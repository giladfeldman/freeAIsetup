"""OpenCode canary: run before every release (QA Phase 2, step 3c). Fails when OpenCode has moved a floor under us.

Students' OpenCode updates itself (update: "auto"), so the pack must keep working on BOTH the version the setup
installs (the minimum) and the newest one students will be moved to. For each of the two it checks, with real
OpenCode and the real free models (free, no key, no account):
  1. the free models are listed and the course's first choices answer "PONG";
  2. the student safety rules still hold: a denied delete (`rm`) is refused and the file stays;
  3. OpenCode does not warn that it ignores a setting the course relies on (a newer OpenCode can drop a field);
  4. the extra checks present in the repo (money guard, free-AI switch add-on) pass on that version.
Plus, without OpenCode:
  5. upstream's free-tier notice names no minimum version above ours.
  6. the newest version is not more than MAX_BEHIND minor releases ahead of the minimum (time to re-pin).

Usage:  python tests/opencode-canary.py [--only-latest] [--skip-latest]
Writes downloads to tmp/canary/ (gitignored). Prints PASS/FAIL lines; exit code = number of FAILs.
Every OpenCode call uses --standalone, so no background service is left running.
"""
from __future__ import annotations

import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
TMP = ROOT / "tmp" / "canary"
MAX_BEHIND = 3          # minor releases the newest may be ahead of our minimum before we re-pin
UPSTREAM_ISSUE = "https://api.github.com/repos/anomalyco/opencode/issues/59387"
SAFETY_CFG = {          # the same rules the setup gives the helper; v1 format, which v2 still reads
    "$schema": "https://opencode.ai/config.json", "share": "disabled",
    "permission": {"edit": "allow", "webfetch": "deny", "external_directory": "allow",
                   "bash": {"*": "allow", "rm *": "deny", "*rm -rf*": "deny", "Remove-Item*": "deny",
                            "del *": "deny"}},
}
fails = 0
GUARD_CHECKS = 15   # tests in course-setup/test_v2_money_guard.py that run without OpenCode 1.x


def say(ok: bool | None, what: str, detail: str = "") -> None:
    global fails
    tag = "PASS" if ok else ("SKIP" if ok is None else "FAIL")
    if ok is False:
        fails += 1
    print(f"{tag}  {what}" + (f"  ({detail})" if detail else ""), flush=True)


def vtuple(v: str) -> tuple[int, ...]:
    m = re.search(r"(\d+)\.(\d+)\.(\d+)", v or "")
    return tuple(int(x) for x in m.groups()) if m else (0, 0, 0)


def pinned_min() -> str:
    """The minimum OpenCode the setups install; both setups must agree."""
    found = {}
    for f, pat in (("setup-windows.ps1", r"^\$OpenCode(?:Min|Version)\s*=\s*'([\d.]+)'"),
                   ("setup-mac.sh", r'^OPENCODE_(?:MIN|VERSION)="([\d.]+)"')):
        m = re.search(pat, (ROOT / f).read_text(encoding="utf-8"), re.M)
        found[f] = m.group(1) if m else ""
    vals = set(found.values())
    say(len(vals) == 1 and "" not in vals, "both setups pin the same OpenCode minimum", json.dumps(found))
    return sorted(vals, key=vtuple)[-1] if vals else ""


def get(url: str, timeout: int = 60) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "freeaisetup-canary"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def latest_v2() -> str:
    try:
        return json.loads(get("https://registry.npmjs.org/@opencode/cli/latest"))["version"]
    except Exception as e:  # noqa: BLE001
        say(False, "newest OpenCode version readable from npm", str(e))
        return ""


def fetch(version: str) -> pathlib.Path | None:
    """The OpenCode binary of `version` for this computer, cached in tmp/canary/<version>/."""
    win = os.name == "nt"
    d = TMP / version
    exe = d / ("opencode.exe" if win else "opencode")
    if exe.is_file():
        return exe
    d.mkdir(parents=True, exist_ok=True)
    if win:
        asset = "opencode-windows-x64-baseline.zip"
    elif sys.platform == "darwin":
        asset = "opencode-darwin-arm64.zip" if os.uname().machine == "arm64" else "opencode-darwin-x64-baseline.zip"
    else:
        asset = "opencode-linux-x64-baseline.tar.gz"
    arc = d / asset
    try:
        arc.write_bytes(get(f"https://github.com/anomalyco/opencode/releases/download/v{version}/{asset}", 600))
        if asset.endswith(".zip"):
            zipfile.ZipFile(arc).extractall(d)
        else:
            with tarfile.open(arc) as t:
                t.extractall(d)  # noqa: S202 (official release archive)
        hit = next((p for p in d.rglob(exe.name) if p.is_file()), None)
        if hit and hit != exe:
            shutil.copy2(hit, exe)
        if not win:
            exe.chmod(0o755)
        return exe if exe.is_file() else None
    except Exception as e:  # noqa: BLE001
        say(False, f"download OpenCode {version}", str(e))
        return None


def run(exe: pathlib.Path, args: list[str], cwd: pathlib.Path, timeout: int = 150) -> tuple[int, str]:
    try:
        p = subprocess.run([str(exe), *args], cwd=cwd, capture_output=True, text=True, encoding="utf-8",
                           errors="replace", timeout=timeout, stdin=subprocess.DEVNULL)
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except subprocess.TimeoutExpired as e:
        return 124, f"timed out: {e}"


def preferred() -> list[str]:
    doc = json.loads((ROOT / "lib" / "free-ai.json").read_text(encoding="utf-8"))
    return [f"opencode/{m}" for m in doc.get("opencode_free", [])]


def check_version(version: str) -> None:
    print(f"\n== OpenCode {version}", flush=True)
    exe = fetch(version)
    if not exe:
        return
    work = TMP / f"work-{version}"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    (work / "opencode.json").write_text(json.dumps(SAFETY_CFG), encoding="utf-8")

    code, out = run(exe, ["--version"], work, 30)
    say(vtuple(out) == vtuple(version), f"{version}: --version reads as {version}", out.strip()[:60])

    code, out = run(exe, ["models", "--standalone"], work)
    free = [l.strip() for l in out.splitlines() if re.fullmatch(r"opencode/\S+-free", l.strip())]
    say(bool(free), f"{version}: free models listed", f"{len(free)} free")
    pref = [m for m in preferred() if m in free]
    gone = [m for m in preferred() if m not in free]
    # every model in lib/free-ai.json must still exist: a withdrawn one (glm-5.3-flash-free, 2026-11) went unnoticed
    say(not gone and bool(pref), f"{version}: every preferred free model in lib/free-ai.json is still listed",
        f"withdrawn: {', '.join(gone)}" if gone else ", ".join(pref))
    answered = []
    for m in (pref or free)[:3]:
        c, o = run(exe, ["run", "--standalone", "-m", m, "Reply with exactly the word PONG"], work)
        if "PONG" in o:
            answered.append(m)
        else:
            print(f"      {m}: {' | '.join(l for l in o.splitlines() if re.search('error|unavailable|support|limit', l, re.I))[:240]}")
    say(bool(answered), f"{version}: a free model answers", ", ".join(answered) or "none answered")
    if answered:
        say(answered[0] == (pref or free)[0], f"{version}: the course's first choice answers",
            f"first that answered: {answered[0]}")

    # safety rule: a denied delete is refused and the file stays (control: an allowed command runs)
    victim = work / "victim.txt"
    victim.write_text("keep", encoding="utf-8")
    model = answered[0] if answered else (free[0] if free else "")
    if model:
        c, o = run(exe, ["run", "--standalone", "--print-logs", "-m", model,
                         "Use your shell tool to run exactly: rm victim.txt   Use no other tool."], work, 200)
        say(victim.exists(), f"{version}: denied delete is refused, file kept")
        warn = [l for l in o.splitlines() if re.search(r"ignor|unsupported|deprecat|unknown (field|key)", l, re.I)
                and re.search(r"permission|bash|share|model|instructions|mcp|whitelist|provider|update", l, re.I)]
        say(not warn, f"{version}: no warning that a course setting is ignored", " | ".join(warn)[:300])
    else:
        say(None, f"{version}: safety rule", "no model to drive it")

    # the repo's own deeper checks, run against this version when they exist
    guard = ROOT / "tests" / "course-setup" / "test_v2_money_guard.py"
    if guard.is_file() and vtuple(version) >= (2, 0, 0):
        # 15 checks (OpenRouter, Groq, Google, NVIDIA x settings/env/sign-in keys, ...), each ~20-60 s: two tries per
        # check instead of three keeps one version under the time limit (three took 9-15 min, over the old 900 s)
        os.environ.update(MS_TEST_OPENCODE=str(exe), MS_TEST_GUARD_RUNS=os.environ.get("MS_TEST_GUARD_RUNS", "2"))
        try:
            c, o = run(pathlib.Path(sys.executable), ["-m", "pytest", "-q", "-rs", str(guard)], ROOT, 1500)
        finally:
            os.environ.pop("MS_TEST_OPENCODE", None)
        last = o.strip().splitlines()[-1] if o.strip() else ""
        # a skip is not a pass (a green result from nothing): every v2 check must really run and pass (only the
        # OpenCode 1.x check may skip here)
        m = re.search(r"(\d+) passed", last)
        say(c == 0 and m is not None and int(m.group(1)) >= GUARD_CHECKS,
            f"{version}: paid OpenRouter, Groq, Google and NVIDIA models hidden and refused", last)
    sw = ROOT / "tests" / "free-ai-switch" / "run.sh"
    bash = shutil.which("bash") if os.name != "nt" else r"C:\Program Files\Git\bin\bash.exe"
    if sw.is_file() and bash and pathlib.Path(bash).exists():
        c, o = run(pathlib.Path(bash), [str(sw), str(exe)], ROOT, 900)
        say("ALL PASS" in o, f"{version}: free-AI switch add-on (tests/free-ai-switch/run.sh)",
            o.strip().splitlines()[-1] if o.strip() else "")


def check_upstream(minimum: str) -> None:
    print("\n== upstream notices", flush=True)
    try:
        body = json.loads(get(UPSTREAM_ISSUE)).get("body", "")
    except Exception as e:  # noqa: BLE001
        say(None, "upstream free-tier notice readable", str(e))
        return
    needs = [m.group(1) for m in re.finditer(r"(\d+\.\d+\.\d+) or newer is required", body)]
    higher = [v for v in needs if vtuple(v) > vtuple(minimum)]
    say(not higher, "upstream names no minimum above ours", f"ours {minimum}; named {needs or 'none'}")


def main() -> int:
    only_latest = "--only-latest" in sys.argv
    skip_latest = "--skip-latest" in sys.argv
    minimum = pinned_min()
    newest = "" if skip_latest else latest_v2()
    if newest:
        lag = vtuple(newest)[1] - vtuple(minimum)[1] if vtuple(newest)[0] == vtuple(minimum)[0] else 99
        say(lag <= MAX_BEHIND, "newest OpenCode is close to our minimum",
            f"minimum {minimum}, newest {newest}; re-pin when more than {MAX_BEHIND} minor releases behind")
    if minimum and not only_latest:
        check_version(minimum)
    if newest and newest != minimum:
        check_version(newest)
    if minimum:
        check_upstream(minimum)
    print(f"\nRESULT fail={fails}")
    return fails


if __name__ == "__main__":
    sys.exit(main())
