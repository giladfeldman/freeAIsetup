"""Test runs never reach the real log box: every place the VM test harness (or a Linux full-install test) starts the setup (an install, an uninstall,
a check) must first set MS_NO_COUNT=1, which switches the anonymous count off (setup-windows.ps1, Send-Result).
Until 2026-12-04 the harness only marked its runs 'local' (MS_LOG_ENV), so each VM run still sent a count.

    python tests/no_count.py [--root <folder>]

A launch is a line that runs install-windows.cmd or setup-windows.ps1 (Start-Process, & powershell -File, & $cmd).
The MS_NO_COUNT line must come before it in the same script block: the same file, and inside the same here-string
when the launch is in one (a here-string runs in the guest as its own script).
"""
import argparse
import pathlib
import re
import sys

LAUNCH = re.compile(r"(Start-Process\b.*\$cmd|-File\s+\S*setup-windows\.ps1|&\s*\$cmd\b|install-windows\.cmd\"?\s*\$\(|"
                    r"-File\s+\"[^\"]*setup-windows\.ps1)", re.I)
SETS = re.compile(r"\$env:MS_NO_COUNT\s*=\s*'1'")
HERE_START = re.compile(r"@['\"]\s*$")
HERE_END = re.compile(r"^['\"]@")


def blocks(lines):
    """Yields (start, end) line ranges: each here-string, and the file itself."""
    start = None
    for i, line in enumerate(lines):
        if start is None and HERE_START.search(line):
            start = i
        elif start is not None and HERE_END.match(line):
            yield start, i
            start = None


def check(path):
    lines = path.read_text(encoding="utf-8-sig").splitlines()
    here = list(blocks(lines))
    bad = []
    for i, line in enumerate(lines):
        if line.lstrip().startswith("#") or not LAUNCH.search(line):
            continue
        lo = 0
        for s, e in here:
            if s < i < e:
                lo = s
        if not any(SETS.search(l) for l in lines[lo:i + 1]):
            bad.append((i + 1, line.strip()[:100]))
    return bad


# The bash twin: a test that runs a real unattended install (setup-mac.sh --yes) on Linux. It needs MS_NO_COUNT=1
# before the run, unless it replaced curl with a stub first (mac-stub*.sh: nothing leaves the container) or pointed
# the log box at a local copy (exit-paths.sh: it tests the sending itself). An uninstall sends nothing on a Mac
# (setup-mac.sh hands it to lib/uninstall-mac.sh before any send_result), so it is not a launch here.
SH_LAUNCH = re.compile(r"setup-mac\.sh\b(?!.*--uninstall).*--yes")
SH_SETS = re.compile(r"(export\s+)?MS_NO_COUNT=1\b|\bmk curl\b|MS_LOG_URL=\"?http://127\.0\.0\.1")


def check_sh(path):
    lines = path.read_text(encoding="utf-8").splitlines()
    bad, n = [], 0
    for i, line in enumerate(lines):
        if line.lstrip().startswith("#") or not SH_LAUNCH.search(line):
            continue
        n += 1
        if not any(SH_SETS.search(l) for l in lines[:i + 1] if not l.lstrip().startswith("#")):
            bad.append((i + 1, line.strip()[:100]))
    return n, bad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=str(pathlib.Path(__file__).resolve().parent.parent))
    root = pathlib.Path(ap.parse_args().root)
    files = sorted((root / "tests" / "vm").glob("*.ps1"))
    if not files:
        print("FAIL no VM harness scripts found under", root / "tests" / "vm")
        print("RESULT pass=0 fail=1")
        return 1
    passed = failed = launches = 0
    sh_launches = 0
    for f in sorted((root / "tests").glob("*.sh")):
        n, bad = check_sh(f)
        sh_launches += n
        for ln, src in bad:
            print(f"FAIL {f.name}:{ln} runs a real install without MS_NO_COUNT=1 (or a curl stub) before it: {src}")
            failed += 1
        passed += n - len(bad)
    if sh_launches == 0:
        print("FAIL found no setup-mac.sh --yes run in tests/*.sh: the pattern no longer matches")
        failed += 1
    for f in files:
        text = f.read_text(encoding="utf-8-sig")
        n = sum(1 for l in text.splitlines() if not l.lstrip().startswith("#") and LAUNCH.search(l))
        launches += n
        bad = check(f)
        for ln, src in bad:
            print(f"FAIL {f.name}:{ln} starts the setup without MS_NO_COUNT=1 before it: {src}")
            failed += 1
        passed += n - len(bad)
    if launches == 0:   # a zero must be a real zero: the harness does start the setup
        print("FAIL found no setup launch in the VM harness: the pattern no longer matches")
        failed += 1
    print(f"RESULT pass={passed} fail={failed}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
