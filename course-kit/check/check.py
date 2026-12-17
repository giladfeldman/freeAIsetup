"""Setup check, Python part: validates the AI's extraction and that the course packages load."""
import csv, pathlib, sys

import pandas as pd  # noqa: F401  (proves the course Python environment works)
import matplotlib    # noqa: F401
import pymupdf       # noqa: F401

out = pathlib.Path(__file__).parent / "out"
# utf-8-sig: a file that starts with a byte-order mark still has "field" as its first column name; the column names are
# read without case or spaces. A file without the two columns gets a plain message, not a Python traceback (production
# 2026-12-03, Mac: the Python step showed only "KeyError: 'field'").
with open(out / "extract.csv", encoding="utf-8-sig", newline="") as f:
    reader = csv.reader(f)
    header = [h.strip().lower() for h in next(reader, [])]
    if "field" not in header or "value" not in header:
        print(f"PYTHON CHECK: the AI's extract.csv does not have the columns field,value,quote "
              f"(its first line: {','.join(header)[:60]!r})")
        sys.exit(1)
    fi, vi = header.index("field"), header.index("value")
    pairs = [(r[fi].strip().lower(), r[vi].strip()) for r in reader if len(r) > max(fi, vi)]
rows = dict(pairs)
twice = sorted({k for k, _ in pairs if [p[0] for p in pairs].count(k) > 1})
if twice:   # a field twice is a contradictory answer: never let the last copy win
    print(f"PYTHON CHECK: the AI's extract.csv has a field more than once: {', '.join(twice)}")
    sys.exit(1)
expected = {"sample_size": "412", "preregistered": "yes", "open_data": "yes"}
problems = [f"{k}: expected {v!r}, got {rows.get(k)!r}" for k, v in expected.items() if rows.get(k, "").lower() != v]
if "t(410)" not in rows.get("test_statistic", "").replace(" ", ""):
    problems.append(f"test_statistic: expected t(410)..., got {rows.get('test_statistic')!r}")
if problems:
    print("PYTHON CHECK: the AI's extraction has problems:\n  " + "\n  ".join(problems))
    sys.exit(1)
(out / "python-ok.txt").write_text("ok", encoding="utf-8")
print("PYTHON CHECK: OK (4 fields correct, pandas/matplotlib/pymupdf load)")
