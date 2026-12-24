"""The course R packages survive slow Wi-Fi: R stops a download after 60 s by default, and on a slow line ggplot2 and
stringi failed that way (Windows VM 2026-12-04; statcheck, which needs ggplot2, failed with them). Both setups must
raise R's limit before installing and give packages that still do not load a second round.

Runs the real R command of each setup (setup-windows.ps1 R-Packages, setup-mac.sh install_r_packages) with a local R,
install.packages replaced by a recorder; nothing is downloaded.
    python tests/r_timeout.py [--root <folder>]
"""
import argparse
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

ap = argparse.ArgumentParser()
ap.add_argument("--root", default=str(pathlib.Path(__file__).resolve().parent.parent))
root = pathlib.Path(ap.parse_args().root)
passed = failed = 0


def check(name, ok, detail=""):
    global passed, failed
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"  {detail}"))
    passed += ok
    failed += not ok


rscript = shutil.which("Rscript")
if not rscript:
    print("FAIL Rscript not found: this test needs a local R")
    print("RESULT pass=0 fail=1")
    sys.exit(1)

# the installer stand-in: records the download limit in force and the packages asked for, installs nothing
STUB = ("install.packages <- function(pkgs, ...) cat('CALL timeout=', getOption('timeout'), ' pkgs=', "
        "paste(pkgs, collapse=','), '\\n', sep=''); ")
FAKE = "zzmsnotapackage"   # never installed, so it is "missing" in every round

win = (root / "setup-windows.ps1").read_text(encoding="utf-8-sig")
m = re.search(r'^\s*\$expr = "(.*install\.packages.*)"\s*$', win, re.M)
check("Windows: the R package command is found", bool(m))
mac = (root / "setup-mac.sh").read_text(encoding="utf-8")
m2 = re.search(r'^\s*run Rscript -e "(.*install\.packages.*)"\s*$', mac, re.M)
check("Mac/Linux: the R package command is found", bool(m2))

cases = []
if m:
    cases.append(("Windows", m.group(1).replace("$pkgs", FAKE).replace("$($script:Cran)", "http://127.0.0.1:9")))
if m2:
    cases.append(("Mac/Linux", m2.group(1).replace("$ua", "").replace("$pkgs", FAKE).replace("$lib", "LIBDIR")
                  .replace("$repo", "http://127.0.0.1:9")))

with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
    env = dict(os.environ, R_LIBS_USER=tmp)
    for name, expr in cases:
        expr = expr.replace("LIBDIR", tmp.replace("\\", "/"))
        r = subprocess.run([rscript, "-e", STUB + expr], capture_output=True, text=True, env=env, timeout=120)
        calls = re.findall(r"CALL timeout=(\d+) pkgs=(\S+)", r.stdout)
        check(f"{name}: the command runs in R", r.returncode == 0, r.stderr[-300:])
        check(f"{name}: download limit at least 15 minutes when installing",
              bool(calls) and all(int(t) >= 900 for t, _ in calls), f"calls {calls}")
        check(f"{name}: a package that still does not load gets a second round",
              len(calls) == 2 and all(p == FAKE for _, p in calls), f"calls {calls}")
    # control: a package that loads is never installed again (base R's 'stats' is always there)
    for name, expr in cases:
        expr = expr.replace(FAKE, "stats").replace("LIBDIR", tmp.replace("\\", "/"))
        r = subprocess.run([rscript, "-e", STUB + expr], capture_output=True, text=True, env=env, timeout=120)
        check(f"{name} (control): a package that loads is not installed", "CALL" not in r.stdout, r.stdout[-200:])

# the Windows R step's own time limit must leave room for two rounds of 15-minute downloads (cross-model review
# 2026-12-05: it was 30 minutes, so a slow line could stop R mid-install)
lim = re.search(r"Run-Native 'Rscript' @\('-e', \"`\"\$expr`\"\"\) (\d+)", win)
check("Windows: the R package step may run an hour (two rounds of slow downloads)", bool(lim) and int(lim.group(1)) >= 3600,
      lim.group(0) if lim else "Run-Native 'Rscript' line not found")

print(f"RESULT pass={passed} fail={failed}")
sys.exit(1 if failed else 0)
