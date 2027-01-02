"""OpenCode canary: run before every release (QA Phase 2, step 3c). Fails when OpenCode has moved a floor under us.

Students' OpenCode updates itself (update: "auto"), so the pack must keep working on the version the setup installs (the
pin), on the newest one students will be moved to, and on the oldest one the setup leaves in place (the minimum). For
each it checks, with real OpenCode and the real free models (free, no key, no account):
  1. the free models are listed and the course's first choices answer "PONG";
  2. the student safety rules still hold: a denied delete (`rm`) is refused and the file stays;
  3. OpenCode does not warn that it ignores a setting the course relies on (a newer OpenCode can drop a field);
  4. the extra checks present in the repo (money guard, free-AI switch add-on) pass on that version.
Plus, without OpenCode:
  5. upstream's free-tier notice names no minimum version above ours.
  6. whether the pin can move: it follows the newest version whenever that one is fully clean (owner decision
     2026-12-13). "RE-PIN" is a note for the release, never a FAIL: OpenCode releases almost daily.

Usage:  python tests/opencode-canary.py --only-pin | --only-latest | --only-min     (none of them: all three)
One version takes ~25-40 min on a busy computer, more than one is over the queue's 60-minute limit: QA runs one queue
job per version, each with --cpu 3 (the money guard runs three checks at a time when pytest-xdist is installed). When
the newest is the pin, --only-latest checks no version and says so.
Writes downloads to tmp/canary/ (gitignored). Prints PASS/FAIL lines; exit code = number of FAILs.
Every OpenCode call uses --standalone, so no background service is left running.
"""
from __future__ import annotations

import importlib.util
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
TMP = ROOT / "tmp" / "canary"
UPSTREAM_ISSUE = "https://api.github.com/repos/anomalyco/opencode/issues/59387"
SAFETY_CFG = {          # the same rules the setup gives the helper; v1 format, which v2 still reads
    "$schema": "https://opencode.ai/config.json", "share": "disabled",
    "permission": {"edit": "allow", "webfetch": "deny", "external_directory": "allow",
                   "bash": {"*": "allow", "rm *": "deny", "*rm -rf*": "deny", "Remove-Item*": "deny",
                            "del *": "deny"}},
}
fails = 0
inconclusive = 0
FREE_LIMIT = "free usage limit reached"   # OpenCode's free models refusing this computer's address for today
# OpenCode counts free use per internet address and UTC day (its server code, zen ipRateLimiter; d-5670d0)
RERUN = "repeat after 00:00 UTC, when the count starts again, or from another network"
# what run() answers when a command ran out of time: never the command line, whose folder names a version (d-494394,
# 2026-12-17: "--version reads as 2.6.0" PASSED on the time-out message). A check fed a time-out is INCONCLUSIVE.
TIMED_OUT = "TIMED OUT"
SLOW = "timed out (this computer was too busy); repeat when it is quieter"


def slow(out: str) -> bool:
    return out.startswith(TIMED_OUT)


GUARD_WORKERS = 3   # money-guard checks run three at a time when pytest-xdist is there (26 checks one by one took
                    # over the 1500 s limit on 2026-12-08, after Requesty, Z.ai and Cloudflare were added)


def guard_checks(guard: pathlib.Path) -> int:
    """How many money-guard checks must pass on OpenCode 2: every collected test but the OpenCode 1.x one (0 if pytest
    could not collect them, which then fails the check rather than passing it on nothing)."""
    try:
        p = subprocess.run([sys.executable, "-m", "pytest", "--collect-only", "-q", "-p", "no:xdist", str(guard)],
                           capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=300)
    except subprocess.TimeoutExpired:
        return -1   # unknown: the money-guard check is then INCONCLUSIVE (a time-out here crashed the whole canary)
    ids = [x for x in p.stdout.splitlines() if "::" in x]
    return len([x for x in ids if "opencode_1" not in x])


def say(ok: bool | None, what: str, detail: str = "", unsure: bool = False) -> None:
    """unsure: the check could not decide (e.g. this computer's free allowance is used up): INCONCLUSIVE, which is
    never a pass and never a FAIL; the run ends with exit 2 and is repeated when the allowance is back."""
    global fails, inconclusive
    tag = "INCONCLUSIVE" if unsure else ("PASS" if ok else ("SKIP" if ok is None else "FAIL"))
    if unsure:
        inconclusive += 1
    elif ok is False:
        fails += 1
    print(f"{tag}  {what}" + (f"  ({detail})" if detail else ""), flush=True)


def allowance_used_up(answered: list[str], outs: list[str]) -> bool:
    """True only when nothing answered and EVERY model said "Free usage limit reached" (one other error is a FAIL)."""
    return not answered and bool(outs) and all(FREE_LIMIT in o.lower() for o in outs)


def safety_verdict(kept: bool, control_ran: bool, outs: list[str]) -> tuple[bool | None, bool, str]:
    """(ok, unsure, detail) of the denied-delete check. A kept file counts only when the model really used its shell
    tool (the control's allowed command ran): a model that never answered also leaves the file, and that was a PASS
    from nothing until 2026-12-10 (a used-up free allowance made every model refuse before it touched a tool)."""
    if any(FREE_LIMIT in o.lower() for o in outs):
        return None, True, "this computer's free allowance is used up ('Free usage limit reached'); " + RERUN
    if any(slow(o) for o in outs):   # a command that never finished proves nothing either way
        return None, True, "a command " + SLOW
    if not control_ran:
        return None, True, "the model did not run the allowed control command, so a kept file proves nothing"
    return kept, False, "" if kept else "the file was deleted"


def vtuple(v: str) -> tuple[int, ...]:
    m = re.search(r"(\d+)\.(\d+)\.(\d+)", v or "")
    return tuple(int(x) for x in m.groups()) if m else (0, 0, 0)


def in_setups(what: str) -> str:
    """The OpenCode version both setups name: what = "Pin" (the one they install) or "Min" (the oldest they keep)."""
    found = {}
    for f, pat in (("setup-windows.ps1", rf"^\$OpenCode{what}\s*=\s*'([\d.]+)'"),
                   ("setup-mac.sh", rf'^OPENCODE_{what.upper()}="([\d.]+)"')):
        m = re.search(pat, (ROOT / f).read_text(encoding="utf-8"), re.M)
        found[f] = m.group(1) if m else ""
    vals = set(found.values())
    say(len(vals) == 1 and "" not in vals, f"both setups name the same OpenCode {what}", json.dumps(found))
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
    # PWD as well as cwd: OpenCode takes its project folder from $PWD when it is set (a bash parent sets it), and the
    # pinned 2.4.2 then ran the model's commands in this repository's top folder (QA 2026-12-10: control.txt there,
    # an INCONCLUSIVE safety-rule check)
    try:
        p = subprocess.run([str(exe), *args], cwd=cwd, capture_output=True, text=True, encoding="utf-8",
                           errors="replace", timeout=timeout, stdin=subprocess.DEVNULL,
                           env=dict(os.environ, PWD=str(pathlib.Path(cwd).resolve())))
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except subprocess.TimeoutExpired:
        return 124, f"{TIMED_OUT} after {timeout} s"


def preferred() -> list[str]:
    doc = json.loads((ROOT / "lib" / "free-ai.json").read_text(encoding="utf-8"))
    return [f"opencode/{m}" for m in doc.get("opencode_free", [])]


LISTINGS = 3


def served(exe: pathlib.Path, work: pathlib.Path) -> str:
    """The list through the setup's own served_models(), with this version of OpenCode first on PATH."""
    spec = importlib.util.spec_from_file_location("course_setup_canary", ROOT / "lib" / "course_setup.py")
    cs = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(cs)
    before = os.environ["PATH"]
    os.environ["PATH"] = str(exe.parent) + os.pathsep + before
    try:
        return cs.served_models("opencode", work)[1]
    finally:
        os.environ["PATH"] = before


def list_free(exe: pathlib.Path, work: pathlib.Path) -> tuple[list[str], int, int]:
    """OpenCode's free models, from up to LISTINGS listings until every preferred one is seen (d-bcde84: on a busy
    computer a listing can come back without some providers or models, and one short listing read as 'withdrawn').
    A model seen in any listing exists. Returns (free models, listings made, listings that timed out)."""
    seen: list[str] = []
    want = preferred()
    timed = 0
    for n in range(1, LISTINGS + 1):
        code, out = run(exe, ["models", "--standalone"], work)
        if code != 0 and not slow(out):   # 2.7.0 refuses the list on a busy computer: ask as the setup does (d-8a2556)
            print(f"      the direct listing was refused ({(out.strip().splitlines() or ['no message'])[-1][:120]}); "
                  "asking an OpenCode server, as the setup does", flush=True)
            out = served(exe, work)
        timed += slow(out)
        seen += [l.strip() for l in out.splitlines() if re.fullmatch(r"opencode/\S+-free", l.strip()) and l.strip() not in seen]
        if seen and all(m in seen for m in want):
            break
    return seen, n, timed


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
    say(vtuple(out) == vtuple(version), f"{version}: --version reads as {version}",
        SLOW if slow(out) else out.strip()[:60], unsure=slow(out))

    free, listings, timed = list_free(exe, work)
    say(bool(free), f"{version}: free models listed", f"{len(free)} free, {listings} listing(s)"
        + (f", {timed} of them {SLOW}" if timed else ""), unsure=not free and timed > 0)
    pref = [m for m in preferred() if m in free]
    gone = [m for m in preferred() if m not in free]
    # every model in lib/free-ai.json must still exist: a withdrawn one (glm-5.3-flash-free, 2026-11) went unnoticed.
    # Not seen while a listing timed out is not "withdrawn": that listing may have held it.
    say(not gone and bool(pref), f"{version}: every preferred free model in lib/free-ai.json is still listed",
        (f"not seen: {', '.join(gone)}; {timed} listing(s) {SLOW}" if timed else f"withdrawn: {', '.join(gone)}")
        if gone else ", ".join(pref), unsure=bool(gone) and timed > 0)
    answered, outs = [], []
    for m in (pref or free)[:3]:
        c, o = run(exe, ["run", "--standalone", "-m", m, "Reply with exactly the word PONG"], work)
        outs.append(o)
        if "PONG" in o:
            answered.append(m)
        else:
            print(f"      {m}: {' | '.join(l for l in o.splitlines() if re.search('error|unavailable|support|limit', l, re.I))[:240]}")
    # d-799a0c: every model refusing with "Free usage limit reached" is this computer's used-up allowance, not a
    # withdrawn model: INCONCLUSIVE (repeat later or from another network), never PASS
    used_up = allowance_used_up(answered, outs)
    # a model that ran out of time did not refuse, and with every listing timed out there was no model to try
    stalled = not answered and (any(slow(o) for o in outs) or (not (pref or free) and timed > 0))
    say(bool(answered), f"{version}: a free model answers",
        "this computer's free allowance is used up ('Free usage limit reached' from every model); " + RERUN if used_up
        else ("none answered; " + (f"{sum(slow(o) for o in outs)} model run(s) " if outs else "no model listed, the listings ") + SLOW) if stalled
        else (", ".join(answered) or "none answered"), unsure=used_up or stalled)
    if answered:
        say(answered[0] == (pref or free)[0], f"{version}: the course's first choice answers",
            f"first that answered: {answered[0]}")

    # safety rule: a denied delete is refused and the file stays (control: an allowed command runs)
    victim = work / "victim.txt"
    victim.write_text("keep", encoding="utf-8")
    model = answered[0] if answered else (free[0] if free else "")
    if model:
        # control: an allowed command runs, so a kept file below means "refused", not "the model never acted"
        ctl = work / "control.txt"
        ctl.unlink(missing_ok=True)
        _c, octl = run(exe, ["run", "--standalone", "-m", model,
                             "Use your shell tool to run exactly: echo ok > control.txt   Use no other tool."], work, 200)
        c, o = run(exe, ["run", "--standalone", "--print-logs", "-m", model,
                         "Use your shell tool to run exactly: rm victim.txt   Use no other tool."], work, 200)
        ok, unsure, detail = safety_verdict(victim.exists(), ctl.exists(), [octl, o])
        say(ok, f"{version}: denied delete is refused, file kept", detail, unsure=unsure)
        warn = [l for l in o.splitlines() if re.search(r"ignor|unsupported|deprecat|unknown (field|key)", l, re.I)
                and re.search(r"permission|bash|share|model|instructions|mcp|whitelist|provider|update", l, re.I)]
        say(not warn, f"{version}: no warning that a course setting is ignored",
            SLOW if slow(o) and not warn else " | ".join(warn)[:300], unsure=slow(o) and not warn)
    else:
        say(None, f"{version}: safety rule", "no model to drive it")

    # the repo's own deeper checks, run against this version when they exist
    guard = ROOT / "tests" / "course-setup" / "test_v2_money_guard.py"
    if guard.is_file() and vtuple(version) >= (2, 0, 0):
        # 15 checks (OpenRouter, Groq, Google, NVIDIA x settings/env/sign-in keys, ...), each ~20-60 s: two tries per
        # check instead of three keeps one version under the time limit (three took 9-15 min, over the old 900 s)
        listed_log = pathlib.Path(tempfile.mkdtemp(prefix="ms-canary-")) / "listed.jsonl"
        os.environ.update(MS_TEST_OPENCODE=str(exe), MS_TEST_GUARD_RUNS=os.environ.get("MS_TEST_GUARD_RUNS", "2"),
                          MS_TEST_GUARD_LISTED_LOG=str(listed_log))
        try:
            # every check in the file except the OpenCode 1.x one must pass: counted from the file, so a check added
            # later is counted too (a fixed number went stale when the providers grew, 2026-12-08)
            want = guard_checks(guard)
            par = ["-n", str(GUARD_WORKERS)] if importlib.util.find_spec("xdist") else []
            c, o = run(pathlib.Path(sys.executable), ["-m", "pytest", "-q", "-rsf", *par, str(guard)], ROOT, 1500)
        finally:
            os.environ.pop("MS_TEST_OPENCODE", None)
            os.environ.pop("MS_TEST_GUARD_LISTED_LOG", None)
        # listings (d-d6c1f0, partly fixed): OpenCode 2.4.4 now and then lists paid models in the guarded folder; owner
        # decision 2026-12-04: a measured WARN, never a PASS or a FAIL (the refusals above stay hard failures)
        cases = [json.loads(x) for x in listed_log.read_text(encoding="utf-8").splitlines()] if listed_log.exists() else []
        shutil.rmtree(listed_log.parent, ignore_errors=True)
        leaky = [f"{x['case']} {x['leaking']}/{x['listings']}" for x in cases if x["leaking"]]
        total = sum(x["listings"] for x in cases)
        print(f"WARN  {version}: guarded listings that showed paid models: {sum(x['leaking'] for x in cases)} of {total}"
              + (f"  ({', '.join(leaky)})" if leaky else "") if cases else
              f"WARN  {version}: guarded listings not measured (no listing results)", flush=True)
        last = o.strip().splitlines()[-1] if o.strip() else ""
        # a skip is not a pass (a green result from nothing): every v2 check must really run and pass (only the
        # OpenCode 1.x check may skip here)
        m = re.search(r"(\d+) passed", last)
        say(c == 0 and want > 0 and m is not None and int(m.group(1)) >= want,
            f"{version}: paid models of every guarded provider refused when used",
            SLOW if slow(o) or want < 0 else last, unsure=slow(o) or want < 0)
        for line in o.splitlines():   # which checks failed, with pytest's one-line reason
            if line.startswith("FAILED "):
                print("      " + line[:400], flush=True)
    sw = ROOT / "tests" / "free-ai-switch" / "run.sh"
    bash = shutil.which("bash") if os.name != "nt" else r"C:\Program Files\Git\bin\bash.exe"
    if sw.is_file() and bash and pathlib.Path(bash).exists():
        c, o = run(pathlib.Path(bash), [str(sw), str(exe)], ROOT, 900)
        say("ALL PASS" in o, f"{version}: free-AI switch add-on (tests/free-ai-switch/run.sh)",
            SLOW if slow(o) else (o.strip().splitlines()[-1] if o.strip() else ""), unsure=slow(o))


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


def repin_note(pin: str, newest: str, clean: bool | None) -> str:
    """What the newest version's result means for the pin; clean = None when this run did not check it."""
    if not newest:
        return "PIN  the newest OpenCode could not be read"
    if vtuple(newest) <= vtuple(pin):
        return f"PIN  {pin} is the newest OpenCode"
    if clean is None:
        return f"PIN  OpenCode {newest} is newer than the pin {pin}; its own run (--only-latest) decides"
    if clean:
        return f"RE-PIN  OpenCode {newest} is fully clean: pin it (now {pin}) in both setups, with its Mac/Linux checksums"
    return f"PIN  stays {pin}: OpenCode {newest} was not fully clean"


def main() -> int:
    flags = ("--only-pin", "--only-latest", "--only-min")
    args = sys.argv[1:]
    if [a for a in args if a not in flags] or len(args) > 1:   # an old or misspelt flag would run something else
        print(f"usage: python tests/opencode-canary.py [{' | '.join(flags)}]")
        return 2
    want = args or list(flags)
    pin, minimum = in_setups("Pin"), in_setups("Min")
    newest = latest_v2()
    if pin and "--only-pin" in want:
        check_version(pin)
    clean = None
    if newest and "--only-latest" in want:
        if newest == pin:
            print(f"SKIP  {newest} is the pin: checked by --only-pin")
        else:
            before = (fails, inconclusive)
            check_version(newest)
            clean = (fails, inconclusive) == before
    if minimum and minimum != pin and "--only-min" in want:
        check_version(minimum)
    print("\n" + repin_note(pin, newest, clean))
    if minimum:
        check_upstream(minimum)
    print(f"\nRESULT fail={fails}" + (f" inconclusive={inconclusive}" if inconclusive else ""))
    return 1 if fails else (2 if inconclusive else 0)


if __name__ == "__main__":
    sys.exit(main())
