#!/usr/bin/env python3
"""A test that installs, writes or deletes in the real home folder runs only inside the Docker test image.

2027-01-02: two such tests were started straight on a laptop and their first lines (rm -rf "$HOME/MetaScience") deleted
the person's real folder. tests/Dockerfile now puts a marker file into the image, and every test of this kind refuses,
as its first command, where the marker is missing.

  python tests/container_only.py               every tests/**/*.sh that needs the line has it, before any command; and
                                               each of them, started here with a throw-away home, stops with exit 2
                                               and leaves that home as it was (skipped inside the image)
  python tests/container_only.py --self-test   made-up scripts the rule must and must not catch
"""
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
MARK = "/etc/metascience-test-image"
GUARD = f'[ -e {MARK} ] || {{ echo "Refused: this test installs and deletes in the home folder. Run it only in the Docker test image (tests/run-tests.ps1)."; exit 2; }}'
HOME_USE = re.compile(r'(?:\b(?:rm|mv|cp|mkdir|tar|touch|ln|rmdir|tee|sed -i)\b[^#\n]*|>\s*"?)(?:\$\{?HOME\b|(?<=[\s"])~/)')
OWN_HOME = re.compile(r'(?:^|[\s;(])HOME="?(?:\$[WTPO]\b|\$\(mktemp|/tmp/)')
GITHUB = re.compile(r'GITHUB_ACTIONS:-\}" = true \].*exit 2')   # mac-real.sh: only on GitHub's own machines


def why(text):
    """Why this script needs the guard, or "" when it does not."""
    code = [ln for ln in text.splitlines() if not ln.lstrip().startswith("#")]
    own = False
    for ln in code:
        if re.search(r'(?<![\w./$}"])/src\b', ln) or re.search(r'[:"\'-]/src\b', ln):
            return "reads /src, the folder of the test image"
        if re.match(r"\s*(sudo|apt-get|useradd)\b", ln):
            return "uses sudo or installs system packages"
        own = own or bool(OWN_HOME.search(ln))
        if not own and HOME_USE.search(ln.replace("\\$", "")):
            return "writes or deletes in $HOME before it has a throw-away one"
    return ""


def first_command(text):
    for ln in text.splitlines():
        s = ln.strip()
        if s and not s.startswith("#"):
            return s
    return ""


def verdict(text):
    if GITHUB.search(text):
        return ""
    w = why(text)
    return f"{w}, but its first command is not the guard line" if w and first_command(text) != GUARD else ""


def self_test():
    g = GUARD + "\n"
    cases = [
        ('#!/bin/bash\nexport PATH=/opt/oc:$PATH\nrm -rf "$HOME/MetaScience"; cp -r /src/course-kit "$HOME/MetaScience"\n', True),   # the one that did it
        ('mkdir -p "$HOME/x"\n', True), ('echo a > "$HOME/.profile"\n', True), ('rm -rf ~/ArticleLibrary\n', True),
        ('S="${1:-/src}"; ls "$S"\n', True), ('sudo mkdir /opt/x\n', True), ('LIB="$HOME/A"\nmkdir -p "${HOME}/A"\n', True),
        ('set -u\n' + g + 'rm -rf "$HOME/x"\n', True),            # the guard is there, but not first
        ('# note\n\n' + g + 'rm -rf "$HOME/x"\n', False),
        ('W="$(mktemp -d)"; export HOME="$W/home"; mkdir -p "$HOME"\n', False),
        ('# rm -rf "$HOME/x" and /src in a note\necho hi\n', False), ('ROOT=x; cat "$ROOT/src/a"\n', False),
    ]
    bad = 0
    for text, want in cases:
        if bool(verdict(text)) != want:
            bad += 1
            print("FAIL self-test:", "should be caught" if want else "should pass", repr(text[:90]))
    print(f"self-test: {len(cases) - bad}/{len(cases)}")
    return 1 if bad else 0


def main():
    if "--self-test" in sys.argv:
        return self_test()
    bad, guarded = 0, []
    scripts = sorted(HERE.rglob("*.sh"))
    for f in scripts:
        text = f.read_text(encoding="utf-8")
        v = verdict(text)
        if v:
            bad += 1
            print(f"FAIL {f.relative_to(HERE)}: {v}")
        elif first_command(text) == GUARD:
            guarded.append(f)
    if MARK not in (HERE / "Dockerfile").read_text(encoding="utf-8"):
        bad += 1
        print("FAIL the Dockerfile does not make the marker, so every guarded test would refuse in Docker too")
    if not guarded:
        bad += 1
        print("FAIL no guarded script found: the search is broken")
    bash = os.environ.get("FAS_BASH") or ("C:/Program Files/Git/bin/bash.exe" if os.name == "nt" else shutil.which("bash"))
    if bad or os.path.exists(MARK) or not bash or not os.path.exists(bash):
        print("the refusal itself was not tried" + (" (fix the lines above first)" if bad else " (test image, or no bash here)"))
    else:   # only scripts proven above to start with the guard are started at all
        for f in guarded:
            with tempfile.TemporaryDirectory() as t:
                keep = pathlib.Path(t, "MetaScience", "mine.txt")
                keep.parent.mkdir()
                keep.write_text("mine")
                env = dict(os.environ, HOME=t, USERPROFILE=t)
                r = subprocess.run([bash, str(f)], cwd=t, env=env, capture_output=True, text=True, timeout=60,
                                   creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
                left = sorted(p.name for p in pathlib.Path(t).rglob("*"))
                if r.returncode != 2 or "Refused" not in r.stdout or left != ["MetaScience", "mine.txt"]:
                    bad += 1
                    print(f"FAIL {f.name} did not refuse: exit {r.returncode}, home now {left}")
    print(f"RESULT {len(scripts)} scripts, {len(guarded)} guarded, fail={bad}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
