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
        got, n = canary.list_free(pathlib.Path("opencode"), pathlib.Path("."))
    finally:
        canary.run = real_run
    check("an incomplete listing is asked again until every preferred free model is seen",
          all(m in got for m in want) and n == 3 and "opencode/extra-free" in got, (got, n))
    answers = ["\n".join(want)]
    canary.run = lambda exe, args, cwd, timeout=150: (0, answers.pop(0) if answers else "")
    try:
        got, n = canary.list_free(pathlib.Path("opencode"), pathlib.Path("."))
    finally:
        canary.run = real_run
    check("a complete first listing is not asked again", n == 1 and got == want, (got, n))
else:
    check("the canary lists free models through list_free (asked again when incomplete)", False, "no list_free")
print(f"RESULT pass={passed} fail={failed}")


def test_all_cases_pass():   # pytest entry: the cases above ran when pytest imported this file
    assert failed == 0


if __name__ == "__main__":
    sys.exit(1 if failed else 0)
