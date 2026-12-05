"""The check's 'R in VS Code' row says why R's languageserver package does not load (d-9805b8).

Production report 2026-11-30 (a Chinese Windows account name): languageserver 0.3.22 was installed but could not load
("Character encoding must be UTF-8, Latin-1 or bytes": it sorts its own file paths in a way R refuses when a folder
name has non-English letters), and the row told the student to run the setup again, which cannot help.
The real R run of this case is tests/nonascii-profile.ps1.

  python tests/course-setup/test_languageserver_row.py      exit code = number of failures
"""
from __future__ import annotations

import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "lib"))
import course_setup  # noqa: E402

FAILS = 0
BUG = (".onLoad failed in loadNamespace() for 'languageserver', details:\n  call: order(x, na.last = na.last, "
       "decreasing = decreasing, method = \"radix\")\n  error: Character encoding must be UTF-8, Latin-1 or bytes")


def case(name: str, ok: bool, got: object) -> None:
    global FAILS
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else f"   got: {got!r}"))
    FAILS += not ok


def row(out: str):
    f = getattr(course_setup, "languageserver_row", None)
    return f(out, "install-windows.cmd") if f else "no languageserver_row"


r = row("LOADS")
case("loads: no row", r is None, r)
r = row(BUG)
case("path bug: WARN naming non-English letters", isinstance(r, tuple) and r[0] == "WARN" and "non-English" in r[2], r)
case("path bug: does not tell the student to run the setup again", isinstance(r, tuple) and "again" not in r[2], r)
r = row("NOT INSTALLED")
case("not installed: run the setup again", isinstance(r, tuple) and "missing" in r[2] and "again" in r[2], r)
r = row("there is no package called 'collections'")
case("other load error: says it does not load, see log", isinstance(r, tuple) and "does not load" in r[2], r)
probe = getattr(course_setup, "LS_PROBE", "")
case("the probe asks R for the load error, not just TRUE/FALSE", "conditionMessage" in probe and "LOADS" in probe, probe)


def test_all_cases_pass():   # pytest entry: the cases above ran when pytest imported this file
    assert FAILS == 0


if __name__ == "__main__":
    sys.exit(FAILS)
