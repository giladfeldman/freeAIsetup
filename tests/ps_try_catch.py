"""A Windows test that stops part-way must say FAIL, never print its pass count as if it had finished (d-1c5377).

In PowerShell a statement-stopping error inside a top-level  try { ... } finally { ... }  runs the finally block and
the script then goes on to its summary line: every check after the stop is skipped and the test ends "N passed,
0 failed" (tests/nonascii-profile.ps1, 2026-12-10: a missing StateDir skipped 5 of the Quarto checks this way).
Every top-level try in a tests/**/*.ps1 that counts checks (defines a Check function) therefore needs a catch that
records a failed check. A probe that only reports (tests/region-probe.ps1) has no Check and is not judged.
    python tests/ps_try_catch.py [FILE ...]     (no files: every tests/**/*.ps1)
Ends with RESULT pass=N fail=N.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
TRY = re.compile(r"^try \{\s*(#.*)?$")
END = re.compile(r"^\}\s*(catch|finally)\b")


def problems(text: str) -> list[str]:
    out, lines = [], text.splitlines()
    if not re.search(r"^function Check\b", text, re.M):
        return out
    for i, line in enumerate(lines):
        if not TRY.match(line):
            continue
        for j in range(i + 1, len(lines)):
            m = END.match(lines[j])
            if m:
                if m.group(1) == "finally":
                    out.append(f"line {i + 1}: top-level try has no catch, so a stop reads as a pass")
                elif not re.search(r"Check\b[^\n]*\$false", "\n".join(lines[j:j + 4])):
                    out.append(f"line {j + 1}: the top-level catch records no failed Check")
                break
    return out


def main() -> int:
    files = [pathlib.Path(a) for a in sys.argv[1:]] or sorted((ROOT / "tests").rglob("*.ps1"))
    # control: the rule must fire on the shape that hid the failure, and pass the fixed shape
    bad = "function Check($n, $ok) {}\ntry {\n  x\n} finally {\n  y\n}\n"
    good = "function Check($n, $ok) {}\ntry {\n  x\n} catch {\n  Check 'the test ran to its end' $false \"$_\"\n} finally {\n  y\n}\n"
    dead = not problems(bad) or problems(good)
    fail = 0
    for f in files:
        for p in problems(f.read_text(encoding="utf-8-sig", errors="replace")):
            fail += 1
            print(f"FAIL {f.relative_to(ROOT) if f.is_relative_to(ROOT) else f}: {p}")
    if dead:
        fail += 1
        print("FAIL control: the rule does not tell the two shapes apart")
    print(f"RESULT pass={len(files) - fail} fail={fail}")
    return 1 if fail else 0


if __name__ == "__main__":
    sys.exit(main())
