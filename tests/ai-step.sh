#!/bin/bash
# Reproduces only the AI step of the check, exactly as course_setup.py runs it, for the current user.
[ -e /etc/metascience-test-image ] || { echo "Refused: this test installs and deletes in the home folder. Run it only in the Docker test image (tests/run-tests.ps1)."; exit 2; }
export PATH=/opt/oc:$PATH
command -v opencode >/dev/null || { echo "BLOCKED no opencode here (mount a folder with it at /opt/oc): nothing tested"; exit 2; }
rm -rf "$HOME/MetaScience"; cp -r /src/course-kit "$HOME/MetaScience"
python3 /src/lib/course_setup.py config --course "$HOME/MetaScience"
cd "$HOME/MetaScience" && python3 - <<'PY'
import sys, pathlib
sys.path.insert(0, "/src/lib")
import course_setup as cs
code, out = cs.sh(cs.oc(["run"], ["--auto", "Follow the instructions in the file check/check-task.md exactly."], logs=True), cwd=pathlib.Path.cwd(), timeout=420)
print("exit", code); print(out[-3000:])
print("extract exists:", (pathlib.Path("check/out/extract.csv")).is_file())
PY
