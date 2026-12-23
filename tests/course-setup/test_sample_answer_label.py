"""The check's Python step says when it checked the ready-made answer instead of the AI's.

Production report 2026-11-30: the AI step failed (no extract.csv), the check then wrote its ready-made answer so that
Python, R and Quarto are still tested, and the Python step said "AI answer verified" about it.
Commands are stood in (every program "succeeds"), so this runs offline in a second.

  python tests/course-setup/test_sample_answer_label.py      exit code = number of failures
"""
from __future__ import annotations

import contextlib
import io
import pathlib
import sys
import tempfile
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "lib"))
import course_setup  # noqa: E402

FAILS = 0


def python_row(skip_ai: bool, ai_writes: bool) -> str:
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as d:
        course = pathlib.Path(d) / "course"
        (course / "check").mkdir(parents=True)

        def sh(cmd, cwd=None, timeout=120, stop_on=()):
            if ai_writes and "run" in cmd and any("check-task.md" in str(a) for a in cmd):
                (course / "check" / "out" / "extract.csv").write_text("field,value\n", encoding="utf-8")
            return 0, ""
        saved = course_setup.sh, course_setup.list_models, time.sleep
        time.sleep = lambda s: None   # the check pauses 30 s before its third AI try
        course_setup.sh, course_setup.list_models = sh, (lambda *a, **k: ["opencode/test-free"])
        try:
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                course_setup.check(course, skip_ai, pathlib.Path(d) / "setup.log", ("python",))
        finally:
            course_setup.sh, course_setup.list_models, time.sleep = saved
        return next((ln for ln in buf.getvalue().splitlines() if "Python step" in ln), "(no Python step row)")


for name, skip_ai, ai_writes, want_ai in (("AI skipped: ready-made answer", True, False, False),
                                          ("AI gave no answer: ready-made answer", False, False, False),
                                          ("AI answered", False, True, True)):
    row = python_row(skip_ai, ai_writes)
    ok = ("AI answer verified" in row) == want_ai and "OK" in row
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else f"   got: {row.strip()}"))
    FAILS += not ok


def test_all_cases_pass():   # pytest entry: the cases above ran when pytest imported this file
    assert FAILS == 0


if __name__ == "__main__":
    sys.exit(FAILS)
