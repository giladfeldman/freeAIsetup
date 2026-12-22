"""The OpenCode canary's verdicts never turn "nothing happened" into a pass (d-cbeffe, 2026-12-10).

A used-up free allowance ('Free usage limit reached' from every model) is INCONCLUSIVE, never PASS or FAIL; the
denied-delete check counts a kept file only when the model really ran the allowed control command (before 2026-12-10 a
model that never answered left the file and the check said PASS).
Run: python tests/course/test_canary_verdicts.py   (ends RESULT pass=N fail=0)"""
import importlib.util
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("canary", ROOT / "tests" / "opencode-canary.py")
canary = importlib.util.module_from_spec(spec)
spec.loader.exec_module(canary)

passed = failed = 0


def check(name, ok, detail=""):
    global passed, failed
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"  {detail}"))
    passed, failed = passed + bool(ok), failed + (not ok)


LIMIT = "Error: Free usage limit reached. Subscribe to OpenCode Go"
v = canary.safety_verdict
check("used-up allowance: the delete check is inconclusive, not a pass", v(True, False, ["", LIMIT])[:2] == (None, True),
      v(True, False, ["", LIMIT]))
check("model never ran the control: inconclusive, not a pass", v(True, False, ["", ""])[:2] == (None, True),
      v(True, False, ["", ""]))
check("control ran, file kept: pass", v(True, True, ["ok", "denied"])[:2] == (True, False), v(True, True, ["ok", "denied"]))
check("control ran, file deleted: FAIL", v(False, True, ["ok", ""])[:2] == (False, False), v(False, True, ["ok", ""]))
check("the re-run advice names 00:00 UTC", "00:00 UTC" in canary.RERUN, canary.RERUN)
check("allowance used up only when every model said so",
      canary.allowance_used_up([], [LIMIT, LIMIT]) and not canary.allowance_used_up([], [LIMIT, "Model unavailable"])
      and not canary.allowance_used_up(["m"], [LIMIT]))

# the pin follows the newest version only when that one was fully clean (owner decision 2026-12-13)
n = canary.repin_note
check("newest clean: RE-PIN names it", n("2.6.6", "2.7.0", True).startswith("RE-PIN  OpenCode 2.7.0"), n("2.6.6", "2.7.0", True))
check("newest not clean: the pin stays", n("2.6.6", "2.7.0", False).startswith("PIN  stays 2.6.6"), n("2.6.6", "2.7.0", False))
check("newest not checked in this run: no verdict on it", "decides" in n("2.6.6", "2.7.0", None), n("2.6.6", "2.7.0", None))
check("newest is the pin: said so", n("2.6.6", "2.6.6", None) == "PIN  2.6.6 is the newest OpenCode", n("2.6.6", "2.6.6", None))
check("2.10.0 counts as newer than 2.6.6", n("2.6.6", "2.10.0", True).startswith("RE-PIN"), n("2.6.6", "2.10.0", True))
check("both setups name one pin and one minimum, the minimum not above the pin", canary.in_setups("Pin") and
      canary.in_setups("Min") and canary.vtuple(canary.in_setups("Min")) <= canary.vtuple(canary.in_setups("Pin")))
save = canary.sys.argv
canary.sys.argv = ["x", "--skip-latest"]
check("the old flag --skip-latest is refused, not taken as 'all'", canary.main() == 2)
canary.sys.argv = save

# say(): an unsure verdict is counted as inconclusive, never as a fail or a pass
before = (canary.fails, canary.inconclusive)
canary.say(None, "x", unsure=True)
check("say(unsure) counts inconclusive only", (canary.fails, canary.inconclusive) == (before[0], before[1] + 1))

# the free-model listing is asked again when a busy computer returns it incomplete (d-bcde84)
if hasattr(canary, "list_free"):
    want = canary.preferred()
    answers = ["\n".join(want[:1]), "", "\n".join(want + ["opencode/extra-free"])]
    real_run = canary.run
    canary.run = lambda exe, args, cwd, timeout=150: (0, answers.pop(0) if answers else "")
    try:
        got, n, _t = canary.list_free(pathlib.Path("opencode"), pathlib.Path("."))
    finally:
        canary.run = real_run
    check("an incomplete listing is asked again until every preferred free model is seen",
          all(m in got for m in want) and n == 3 and "opencode/extra-free" in got, (got, n))
    answers = ["\n".join(want)]
    canary.run = lambda exe, args, cwd, timeout=150: (0, answers.pop(0) if answers else "")
    try:
        got, n, _t = canary.list_free(pathlib.Path("opencode"), pathlib.Path("."))
    finally:
        canary.run = real_run
    check("a complete first listing is not asked again", n == 1 and got == want, (got, n))
else:
    check("the canary lists free models through list_free (asked again when incomplete)", False, "no list_free")

# a command that runs out of time is INCONCLUSIVE, never PASS and never a finding about OpenCode (d-494394, 2026-12-17:
# on a loaded computer "--version reads as 2.6.0" PASSED on the time-out message, whose command line holds the folder
# name 2.6.0, and every listing that timed out read as "0 free models, every preferred one withdrawn"). Tested through
# the real run(): subprocess.run itself times out. Each check that runs a program: version, listings, answers, the
# safety rule's two commands, the ignored-setting warning, the money guard and the free-AI switch.
import contextlib, io, subprocess  # noqa: E402
real_sub, real_fetch = canary.subprocess.run, canary.fetch


def timing_out(answer=None):
    """subprocess.run stand-in: `answer(args)` gives (code, out), or None for a time-out."""
    def fake(cmd, **kw):
        got = answer(cmd) if answer else None
        if got is None:
            raise subprocess.TimeoutExpired(cmd, kw.get("timeout", 1))
        return subprocess.CompletedProcess(cmd, got[0], got[1], "")
    return fake


def run_version(answer=None):
    canary.subprocess.run = timing_out(answer)
    canary.fetch = lambda v: pathlib.Path(f"C:/canary/{v}/opencode.exe")
    before = (canary.fails, canary.inconclusive)
    buf = io.StringIO()
    try:
        with contextlib.redirect_stdout(buf):
            canary.check_version("2.6.0")
    finally:
        canary.subprocess.run, canary.fetch = real_sub, real_fetch
    lines = [l for l in buf.getvalue().splitlines() if l.split("  ")[0] in ("PASS", "FAIL", "INCONCLUSIVE", "SKIP")]
    return lines, canary.fails - before[0], canary.inconclusive - before[1]


lines, nf, ni = run_version()
check("everything timed out: no PASS", not [l for l in lines if l.startswith("PASS")], lines)
check("everything timed out: no FAIL (nothing was learned about OpenCode)", nf == 0 and not [l for l in lines if l.startswith("FAIL")], lines)
check("everything timed out: counted inconclusive", ni >= 3, (ni, lines))
check("everything timed out: nothing called withdrawn", not [l for l in lines if "withdrawn:" in l], lines)

want = canary.preferred()
def listed_then_slow(cmd):   # version and listings answer; every model run times out
    a = " ".join(map(str, cmd))
    if "--version" in a:
        return 0, "2.6.0"
    if " models " in f" {a} ":
        return 0, "\n".join(want)
    return None
lines, nf, ni = run_version(listed_then_slow)
check("listing answered, models timed out: the listing checks pass", any(l.startswith("PASS") and "free models listed" in l for l in lines), lines)
check("listing answered, models timed out: 'a free model answers' is INCONCLUSIVE", any(l.startswith("INCONCLUSIVE") and "a free model answers" in l for l in lines), lines)
check("listing answered, models timed out: no FAIL", nf == 0, lines)

def control_ran_delete_slow(cmd):   # the control command runs, the delete command times out (file stays)
    a = " ".join(map(str, cmd))
    if "--version" in a:
        return 0, "2.6.0"
    if " models " in f" {a} ":
        return 0, "\n".join(want)
    if "PONG" in a:
        return 0, "PONG"
    if "control.txt" in a:
        (canary.TMP / "work-2.6.0" / "control.txt").write_text("ok", encoding="utf-8")
        return 0, "ok"
    return None
lines, nf, ni = run_version(control_ran_delete_slow)
check("delete command timed out with the file kept: INCONCLUSIVE, not a pass", any(l.startswith("INCONCLUSIVE") and "denied delete" in l for l in lines), lines)
check("delete command timed out: the ignored-setting check is not a pass", not any(l.startswith("PASS") and "ignored" in l for l in lines), lines)
print(f"RESULT pass={passed} fail={failed}")


def test_all_cases_pass():   # pytest entry: the cases above ran when pytest imported this file
    assert failed == 0


if __name__ == "__main__":
    sys.exit(1 if failed else 0)
