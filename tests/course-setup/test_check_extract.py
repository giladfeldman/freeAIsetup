"""The setup check's Python part (course-kit/check/check.py) reads the AI's extract.csv. A file whose first line was not
exactly "field,value,quote" crashed it with a traceback: the Python step showed only "KeyError: 'field'" (production
2026-12-03, Mac). Each header shape: plain, with a byte-order mark, in capitals or with spaces (all still checked),
and without the columns (a plain message, exit 1, no traceback). pandas, matplotlib and pymupdf are stood in.
  python tests/course-setup/test_check_extract.py [<repo folder>]   (another folder = the old code)
"""
from __future__ import annotations

import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
ROWS = ('"sample_size","412","412 participants"\n"preregistered","yes","preregistered"\n'
        '"open_data","yes","openly available"\n"test_statistic","t(410) = 2.15, p = .032","t(410) = 2.15"\n')
CASES = {  # name: (file bytes, should pass)
    "plain header": (("field,value,quote\n" + ROWS).encode(), True),
    "byte-order mark": (b"\xef\xbb\xbf" + ("field,value,quote\n" + ROWS).encode(), True),
    "capitals and spaces": ((" Field , Value ,Quote\n" + ROWS).encode(), True),
    "capital field names": (("field,value,quote\n" + ROWS.replace('"sample_size"', '"Sample_Size"')).encode(), True),
    "no header": (ROWS.encode(), False),
    "other column names": (("item,answer,source\n" + ROWS).encode(), False),
    "empty file": (b"", False),
    # a field twice is a contradictory answer, even when the last copy is right (cross-model review 2026-12-17: once
    # field names were read without case, "Sample_Size" silently replaced an earlier wrong "sample_size")
    "a field twice, other case": (("field,value,quote\n\"sample_size\",\"999\",\"x\"\n"
                                   + ROWS.replace('"sample_size"', '"Sample_Size"')).encode(), False),
    "a field twice, same case": (("field,value,quote\n\"sample_size\",\"999\",\"x\"\n" + ROWS).encode(), False),
}


def run(root: pathlib.Path) -> int:
    passed = failed = 0
    with tempfile.TemporaryDirectory(prefix="ms-checkpy-", ignore_cleanup_errors=True) as tmp:
        t = pathlib.Path(tmp)
        (t / "stubs").mkdir()
        for m in ("pandas", "matplotlib", "pymupdf"):
            (t / "stubs" / f"{m}.py").write_text("", encoding="utf-8")
        (t / "check" / "out").mkdir(parents=True)
        shutil.copy(root / "course-kit" / "check" / "check.py", t / "check" / "check.py")
        for name, (data, good) in CASES.items():
            (t / "check" / "out" / "extract.csv").write_bytes(data)
            (t / "check" / "out" / "python-ok.txt").unlink(missing_ok=True)
            r = subprocess.run([sys.executable, str(t / "check" / "check.py")], capture_output=True, text=True,
                               env={"PYTHONPATH": str(t / "stubs"), "SYSTEMROOT": __import__("os").environ.get("SYSTEMROOT", "")})
            out = (r.stdout + r.stderr).strip()
            last = (out.splitlines() or [""])[-1]
            if good:
                ok = r.returncode == 0 and (t / "check" / "out" / "python-ok.txt").is_file()
            else:   # the setup shows the last line: it must say what is wrong, in words, not a Python error
                ok = r.returncode == 1 and "Traceback" not in out and last.startswith("PYTHON CHECK:")
            if ok:
                passed += 1
            else:
                failed += 1
                print(f"FAIL {name}: exit {r.returncode}, last line {last!r}")
    print(f"{passed} passed, {failed} failed")
    return failed


def test_check_extract() -> None:
    assert run(ROOT) == 0


if __name__ == "__main__":
    sys.exit(run(pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT))
