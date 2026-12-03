"""Every function a bash test lifts out of a setup script brings the setup functions it calls (the bash twin of
tests/lifted-helpers.ps1).

The Mac tests copy functions out of setup-mac.sh / install.sh with  eval "$(sed -n '/^name() {/,/^}/p' file)".
A range /^f() {/,/^}/ also runs past a function that ends with "; }" and copies the next one a second time, garbled.
When a lifted function later starts calling another setup function the test did not lift, bash runs it as a missing
command: the output goes blank and the test checks the wrong thing (2026-12-03: scrub() began calling name_worth and
scrub_sed, tests/exit-paths.sh did not lift them, every reason in its result arrived empty).
For each test, every setup function called by a lifted one must be lifted in the same test or defined by the test.
  python tests/lifted_helpers_sh.py [<repo folder>]
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[1])
EVAL = re.compile(r"""eval "\$\(sed -n '([^']*)' ([^)]*?)\)\"""")
DEF = re.compile(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\(\) \{", re.M)


def source_of(ref: str) -> pathlib.Path | None:
    for name in ("setup-mac.sh", "install.sh"):
        if name in ref:
            return ROOT / name
    if ref.strip('"') == "$setup":   # tests/oc-version.sh: setup="$ROOT/setup-mac.sh"
        return ROOT / "setup-mac.sh"
    return None


def bre(pat: str) -> re.Pattern:
    """a sed basic regular expression as a Python one: ( ) { } + ? | are plain characters there"""
    out, i = "", 0
    while i < len(pat):
        c = pat[i]
        if c == "\\" and i + 1 < len(pat):
            out += re.escape(pat[i + 1]); i += 2; continue
        out += re.escape(c) if c in "(){}+?|" else c
        i += 1
    return re.compile(out)


def lifted(expr: str, text: str) -> str:
    """the lines a sed -n '/a/,/b/p; /c/p' expression prints"""
    lines, out = text.split("\n"), []
    for part in [p.strip() for p in re.split(r";\s*(?=/)", expr) if p.strip()]:   # a pattern may hold ";" itself
        m = re.fullmatch(r"/(.*?)/(?:,/(.*?)/)?p", part)
        if not m:
            continue
        a, b = bre(m.group(1)), m.group(2) and bre(m.group(2))
        i = 0
        while i < len(lines):
            if a.search(lines[i]):
                if not b:
                    out.append(lines[i]); i += 1; continue
                j = i + 1
                while j < len(lines) and not b.search(lines[j]):
                    j += 1
                out.extend(lines[i:j + 1]); i = j + 1
            else:
                i += 1
    return "\n".join(out)


def calls(code: str, names: set[str]) -> set[str]:
    code = re.sub(r"(?m)#.*$", "", code)
    code = re.sub(r"'[^'\n]*'", "''", code)   # sed scripts and other quoted text are not calls
    return {n for n in names if re.search(r"(?<![\w$.{-])" + re.escape(n) + r"(?![\w(-])", code)}


def main() -> int:
    passed = failed = 0
    for test in sorted((ROOT / "tests").rglob("*.sh")):
        t = test.read_text(encoding="utf-8", errors="replace")
        evals = EVAL.findall(t)
        if not evals:
            continue
        own = set(DEF.findall(t))
        got: dict[pathlib.Path, set[str]] = {}
        code: dict[pathlib.Path, str] = {}
        for expr, ref in evals:
            src = source_of(ref)
            if not src or not src.exists():
                continue
            body = lifted(expr, src.read_text(encoding="utf-8", errors="replace"))
            twice = sorted({f for f in DEF.findall(body) if DEF.findall(body).count(f) > 1})
            if twice:   # a range that runs past its function's end (one ending "; }") copies the next one again, garbled
                failed += 1
                print(f"FAIL {test.relative_to(ROOT).as_posix()}: '{expr[:60]}' copies {', '.join(twice)} twice (a range runs past a function's end)")
            got.setdefault(src, set()).update(DEF.findall(body))
            code[src] = code.get(src, "") + "\n" + body
        for src, names in got.items():
            defined = set(DEF.findall(src.read_text(encoding="utf-8", errors="replace")))
            need = calls(code[src], defined) - names - own
            rel = test.relative_to(ROOT).as_posix()
            if need:
                failed += 1
                print(f"FAIL {rel}: lifts {', '.join(sorted(names))} from {src.name} but not what they call: {', '.join(sorted(need))}")
            else:
                passed += 1
                print(f"PASS {rel}: {src.name} functions lifted with their helpers ({len(names)})")
    print(f"RESULT pass={passed} fail={failed}")
    return 1 if failed or not passed else 0


if __name__ == "__main__":
    sys.exit(main())
