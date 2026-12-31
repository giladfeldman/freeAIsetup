"""The optional consult step: the same pinned, checksum-checked install as article-finder (one routine for both),
consult's own installer exits read the right way, and the check row says only what it checked.

Offline: the release file is built here and served as a file:// address; consult's installer and uv are stood in
(no real home folder is touched).

  python tests/course-setup/test_consult_skill.py      exit code = number of failures
"""
from __future__ import annotations

import hashlib
import io
import pathlib
import shutil
import sys
import tarfile
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "lib"))
import course_setup  # noqa: E402

FAILS = 0
C = course_setup.CONSULT


def check(name: str, ok: bool, detail: str = "") -> None:
    global FAILS
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"  [{detail}]"))
    FAILS += 0 if ok else 1


def make_tar(path: pathlib.Path, top: str) -> str:
    with tarfile.open(path, "w:gz") as tf:
        for name in (top, f"{top}/SKILL.md", f"{top}/install.sh", f"{top}/install.ps1"):
            ti = tarfile.TarInfo(name)
            if name == top:
                ti.type = tarfile.DIRTYPE
                tf.addfile(ti)
            else:
                data = f"---\nname: {top}\n---\n".encode()
                ti.size = len(data)
                tf.addfile(ti, io.BytesIO(data))
    return hashlib.sha256(path.read_bytes()).hexdigest()


def landed(home: pathlib.Path, cmd: list, name: str, marker: str) -> None:
    """What the skill's own installer does: a copy of the release with its marker (cmd holds the unpacked installer)."""
    src = pathlib.Path([c for c in cmd if str(c).endswith(("install.ps1", "install.sh"))][0]).parent
    dest = home / ".config" / "opencode" / "skills" / name
    shutil.rmtree(dest, ignore_errors=True)
    shutil.copytree(src, dest)
    (dest / marker).write_text("x", encoding="utf-8")


def main() -> int:
    real_sh, real_dirs = course_setup.sh, course_setup.skill_dirs
    with tempfile.TemporaryDirectory() as d:
        d = pathlib.Path(d)
        rel = d / "consult.tar.gz"
        sha = make_tar(rel, "consult")
        calls: list[list[str]] = []
        log: list[str] = []
        answer = [0, "opencode: installed\n"]

        def fake_sh(cmd, cwd=None, timeout=120, stop_on=()):
            calls.append([str(c) for c in cmd])
            if lands[0]:
                landed(d / "install-home", cmd, "consult", C.marker)
            return answer[0], answer[1]
        lands = [True]   # does the installer leave its copy
        course_setup.sh = fake_sh
        course_setup.skill_dirs = lambda name, home=None: real_dirs(name, home or d / "install-home")
        try:
            # 1. pinned release: the URL names the version, the checksum is a SHA-256
            check("pinned URL names consult's version",
                  C.url.endswith(f"/consult/releases/download/v{C.version}/consult-v{C.version}.tar.gz"), C.url)
            check("pinned checksum is a SHA-256", len(C.sha256) == 64 and all(ch in "0123456789abcdef" for ch in C.sha256))
            check("consult is an opt-in part the check knows", "consult" in course_setup.EXTRA_PARTS
                  and course_setup.SKILLS["consult"] is C)

            # 2. a checksum mismatch is never installed
            rc = course_setup.install_skill(C, ["opencode"], log.append, url=rel.as_uri(), sha256="0" * 64)
            check("checksum mismatch: exit 1, installer not run", rc == 1 and calls == [], f"{rc} {calls}")

            # 3. the matching file: consult's own installer, the chosen assistants
            rc = course_setup.install_skill(C, ["opencode", "codex"], log.append, url=rel.as_uri(), sha256=sha)
            check("matching checksum: exit 0", rc == 0, f"{rc} {log}")
            check("consult's installer, agents as one list", len(calls) == 1 and "consult" in calls[0][-3]
                  and calls[0][-1] == "opencode,codex", str(calls))

            # 4. an article-finder release file is not consult (other top folder): refused
            other = d / "af.tar.gz"
            osha = make_tar(other, "article-finder")
            calls.clear(); log.clear()
            rc = course_setup.install_skill(C, ["opencode"], log.append, url=other.as_uri(), sha256=osha)
            check("another skill's file: refused", rc == 1 and calls == [] and any("unexpected entry" in x for x in log),
                  f"{rc} {log}")

            # 5. consult's installer exit 3 = installed, no Python 3.9+: exit 4 only when the skill really is there
            answer[:] = [3, "WARNING: Python 3.9 or newer was not found.\n"]
            rc = course_setup.install_skill(C, ["opencode"], log.append, url=rel.as_uri(), sha256=sha)
            check("installed without Python: exit 4", rc == 4, str(rc))
            shutil.rmtree(d / "install-home")
            lands[0] = False
            rc = course_setup.install_skill(C, ["opencode"], log.append, url=rel.as_uri(), sha256=sha)
            check("exit 3 but nothing installed: exit 1", rc == 1, str(rc))
            answer[:] = [0, "opencode: installed\n"]
            rc = course_setup.install_skill(C, ["opencode"], log.append, url=rel.as_uri(), sha256=sha)
            check("the installer says OK but nothing is there: exit 1", rc == 1, str(rc))
            answer[:] = [1, "opencode: NOT INSTALLED. Could not create a backup folder.\nnote: a different skill was seen\n"]
            rc = course_setup.install_skill(C, ["opencode"], log.append, url=rel.as_uri(), sha256=sha)
            check("another fault that mentions a different skill: exit 1", rc == 1, str(rc))

            # 6. a different skill called consult: left alone
            answer[:] = [1, "opencode: NOT INSTALLED. /h/.config/opencode/skills/consult is a different skill called consult, not one\n"]
            rc = course_setup.install_skill(C, ["opencode"], log.append, url=rel.as_uri(), sha256=sha)
            check("different skill of that name: exit 3", rc == 3, str(rc))

            # 7. the check row: only what it checked (the engine starts, the pinned version)
            home = d / "home"
            st, det = course_setup.consult_check_row(lambda *a: None, home=home)
            check("not installed: FAIL", st == "FAIL" and "not installed" in det, f"{st} {det}")
            theirs = home / ".claude" / "skills" / "consult"   # the student's own, for an assistant not chosen
            theirs.mkdir(parents=True)
            (theirs / "SKILL.md").write_text("x", encoding="utf-8")
            st, _ = course_setup.consult_check_row(lambda *a: None, home=home)
            check("different skill only where the setup does not install: FAIL, run it again", st == "FAIL", st)
            st, _ = course_setup.consult_check_row(lambda *a: None, home=home, parts=("claude",))
            check("different skill in a chosen assistant's folder: WARN", st == "WARN", st)
            skill = home / ".config" / "opencode" / "skills" / "consult"
            (skill / "scripts").mkdir(parents=True)
            (skill / "SKILL.md").write_text("x", encoding="utf-8")
            st, _ = course_setup.consult_check_row(lambda *a: None, home=home)
            check("no installer marker, a different skill: WARN, as in the setup", st == "WARN", st)
            (skill / C.marker).write_text("x", encoding="utf-8")
            calls.clear()
            answer[:] = [0, f"consult {C.version}\n"]
            st, det = course_setup.consult_check_row(lambda *a: None, home=home)
            check("pinned version starts: OK", st == "OK" and C.version in det, f"{st} {det}")
            check("the check asks no model (only --version)", len(calls) == 1 and calls[0][-1] == "--version", str(calls))
            answer[:] = [0, f"warning: uv says something\nconsult {C.version}\n"]
            st, _ = course_setup.consult_check_row(lambda *a: None, home=home)
            check("a warning line before the version: OK", st == "OK", st)
            answer[:] = [0, "consult 1.1.0\n"]
            st, _ = course_setup.consult_check_row(lambda *a: None, home=home)
            check("another version: FAIL", st == "FAIL", st)
            answer[:] = [127, "uv: not found"]
            st, _ = course_setup.consult_check_row(lambda *a: None, home=home)
            check("does not start: FAIL", st == "FAIL", st)
        finally:
            course_setup.sh, course_setup.skill_dirs = real_sh, real_dirs
    print(f"{FAILS} failure(s)")
    return FAILS


def test_all_cases_pass():   # pytest entry
    assert main() == 0


if __name__ == "__main__":
    sys.exit(main())
