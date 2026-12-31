"""The optional article-finder step: a download that does not match the pinned checksum is never installed, an
unexpected entry in the release file is refused, and the check row tells the student the truth.

Offline: the release file is built here and served as a file:// address; article-finder's installer and uv are
stood in (no real home folder is touched).

  python tests/course-setup/test_article_finder.py      exit code = number of failures
"""
from __future__ import annotations

import hashlib
import io
import json
import os
import pathlib
import shutil
import sys
import tarfile
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "lib"))
import course_setup  # noqa: E402

FAILS = 0


def check(name: str, ok: bool, detail: str = "") -> None:
    global FAILS
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"  [{detail}]"))
    FAILS += 0 if ok else 1


def make_tar(path: pathlib.Path, entries: list[tuple[str, str]]) -> str:
    """entries: (name, kind) with kind file / dir / symlink; returns the SHA-256 of the file written."""
    with tarfile.open(path, "w:gz") as tf:
        for name, kind in entries:
            ti = tarfile.TarInfo(name)
            if kind == "dir":
                ti.type = tarfile.DIRTYPE
                tf.addfile(ti)
            elif kind == "symlink":
                ti.type = tarfile.SYMTYPE
                ti.linkname = "/etc/passwd"
                tf.addfile(ti)
            else:
                data = b"---\nname: article-finder\n---\nSKILL_DIR: x\n"
                ti.size = len(data)
                tf.addfile(ti, io.BytesIO(data))
    return hashlib.sha256(path.read_bytes()).hexdigest()


GOOD = [("article-finder", "dir"), ("article-finder/SKILL.md", "file"), ("article-finder/install.sh", "file"),
        ("article-finder/install.ps1", "file")]


def landed(home: pathlib.Path, cmd: list, name: str, marker: str) -> None:
    """What the skill's own installer does: a copy of the release with its marker (cmd holds the unpacked installer)."""
    src = pathlib.Path([c for c in cmd if str(c).endswith(("install.ps1", "install.sh"))][0]).parent
    dest = home / ".config" / "opencode" / "skills" / name
    shutil.rmtree(dest, ignore_errors=True)
    shutil.copytree(src, dest)
    (dest / marker).write_text("x", encoding="utf-8")


def main() -> int:
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as d:
        d = pathlib.Path(d)
        rel = d / "rel.tar.gz"
        sha = make_tar(rel, GOOD)
        url = rel.as_uri()
        calls: list[list[str]] = []
        real_sh = course_setup.sh

        def fake_sh(cmd, cwd=None, timeout=120, stop_on=()):
            calls.append([str(c) for c in cmd])
            landed(d / "install-home", cmd, "article-finder", course_setup.AF_MARKER)
            return 0, "opencode: installed to /home/x/.config/opencode/skills/article-finder\n"
        course_setup.sh = fake_sh
        log: list[str] = []
        real_dirs = course_setup.skill_dirs   # never the real skill folders of this computer
        course_setup.skill_dirs = lambda name, home=None: real_dirs(name, home or d / "install-home")

        # 1. a download whose checksum differs: refused, the installer never runs
        rc = course_setup.install_article_finder(["opencode"], log.append, url=url, sha256="0" * 64)
        check("checksum mismatch: exit 1", rc == 1, str(rc))
        check("checksum mismatch: installer not run", calls == [], str(calls))
        check("checksum mismatch: says so", any("does not match its published checksum" in x for x in log), str(log))

        # 2. the matching file: unpacked and article-finder's own installer runs with the chosen assistants
        log.clear()
        rc = course_setup.install_article_finder(["opencode", "claude"], log.append, url=url, sha256=sha)
        check("matching checksum: exit 0", rc == 0, f"{rc} {log}")
        check("installer run once", len(calls) == 1, str(calls))
        if calls:
            c = calls[0]
            check("installer is article-finder's own", c[-3].endswith(("install.ps1", "install.sh")), str(c))
            check("agents passed as one list", c[-1] == "opencode,claude", str(c))

        # 3. an assistant name the installer does not know never reaches it; none left means OpenCode
        calls.clear()
        course_setup.install_article_finder(["bogus"], log.append, url=url, sha256=sha)
        check("unknown assistant dropped, OpenCode used", bool(calls) and calls[0][-1] == "opencode", str(calls))

        # 4. a different skill of that name already there: left alone (exit 3), never replaced
        def taken_sh(cmd, cwd=None, timeout=120, stop_on=()):
            return 1, ("opencode: NOT INSTALLED. /h/.config/opencode/skills/article-finder is a different skill called "
                       "article-finder, not one\n")
        course_setup.sh = taken_sh
        rc = course_setup.install_article_finder(["opencode"], log.append, url=url, sha256=sha)
        check("different skill of that name: exit 3", rc == 3, str(rc))
        course_setup.sh = fake_sh

        # 5. a release file with unexpected entries is never unpacked
        for label, entries in [("'..' path", GOOD + [("article-finder/../../evil.txt", "file")]),
                               ("link", GOOD + [("article-finder/link", "symlink")]),
                               ("other top folder", GOOD + [("other/SKILL.md", "file")]),
                               ("absolute path", GOOD + [("/tmp/evil.txt", "file")])]:
            bad = d / "bad.tar.gz"
            bsha = make_tar(bad, entries)
            calls.clear(); log.clear()
            rc = course_setup.install_article_finder(["opencode"], log.append, url=bad.as_uri(), sha256=bsha)
            check(f"refused: {label}", rc == 1 and calls == [] and any("unexpected entry" in x for x in log),
                  f"{rc} {calls} {log}")
        check("nothing escaped the temp folder", not (d / "evil.txt").exists() and not (d.parent / "evil.txt").exists())

        # 6. the check row
        home = d / "home"
        out = d / "out"
        rec: list[tuple] = []
        st, det = course_setup.af_check_row(out, lambda *a: rec.append(a), home=home)
        check("not installed: FAIL", st == "FAIL" and "not installed" in det, f"{st} {det}")
        theirs = home / ".agents" / "skills" / "article-finder"   # the student's own, for an assistant not chosen
        theirs.mkdir(parents=True)
        (theirs / "SKILL.md").write_text("x", encoding="utf-8")
        st, _ = course_setup.af_check_row(out, lambda *a: None, home=home)
        check("different skill only where the setup does not install: FAIL, run it again", st == "FAIL", st)
        st, _ = course_setup.af_check_row(out, lambda *a: None, home=home, parts=("codex",))
        check("different skill in a chosen assistant's folder: WARN", st == "WARN", st)
        skill = home / ".config" / "opencode" / "skills" / "article-finder"
        (skill / "scripts").mkdir(parents=True)
        (skill / "SKILL.md").write_text("x", encoding="utf-8")
        st, _ = course_setup.af_check_row(out, lambda *a: None, home=home)
        check("a folder without the installer's marker is not ours: WARN, as in the setup", st == "WARN", st)
        (skill / course_setup.AF_MARKER).write_text("x", encoding="utf-8")

        seen_repo: list[str | None] = []

        def row(code: int, payload: dict | str) -> tuple[str, str]:
            text = payload if isinstance(payload, str) else json.dumps(payload)

            def fake(cmd, cwd=None, timeout=120, stop_on=()):
                seen_repo.append(os.environ.get("ARTICLE_REPOSITORY"))
                return code, "note: x\n" + text
            course_setup.sh = fake
            return course_setup.af_check_row(out, lambda *a: None, home=home)

        # the student's own library (or any ARTICLE_REPOSITORY set here) never answers for the check
        os.environ["ARTICLE_REPOSITORY"] = str(d / "students-own-library")
        row(0, {"status": "found"})
        check("check uses an empty library of its own", seen_repo[-1] == str(out / "article-finder-test" / "library")
              and (out / "article-finder-test" / "library").is_dir(), str(seen_repo))
        check("the setting is put back afterwards", os.environ.get("ARTICLE_REPOSITORY") == str(d / "students-own-library"))
        del os.environ["ARTICLE_REPOSITORY"]

        st, det = row(0, {"status": "found", "path": "x.pdf"})
        check("found: OK", st == "OK" and "found" in det, f"{st} {det}")
        st, det = row(0, {"status": "found_unverified"})
        check("found but not verified: OK, says not verified", st == "OK" and "not verified" in det, f"{st} {det}")
        st, det = row(2, {"status": "error", "error": "ConfigError: No email address configured. Unpaywall, ..."})
        check("no email yet: OK, says the AI will ask", st == "OK" and "email" in det, f"{st} {det}")
        st, det = row(3, {"status": "incomplete"})
        check("sources blocked: WARN", st == "WARN", f"{st} {det}")
        st, det = row(2, {"status": "error", "error": "repository corrupt"})
        check("other error: FAIL", st == "FAIL", f"{st} {det}")
        st, det = row(127, "uv not found on PATH")
        check("uv missing: FAIL", st == "FAIL", f"{st} {det}")
        st, det = row(0, 'fetching {a} and {"b": 1}\n{"status": "found", "path": "x.pdf"}\nclosed {c}\n')
        check("braces in the log lines around the answer: still OK", st == "OK", f"{st} {det}")
        course_setup.sh, course_setup.skill_dirs = real_sh, real_dirs

        # 7. the pinned file name and checksum match the version
        check("pinned URL names the pinned version",
              f"/v{course_setup.AF_VERSION}/article-finder-v{course_setup.AF_VERSION}.tar.gz" in course_setup.AF_URL)
        check("pinned checksum is a SHA-256", len(course_setup.AF_SHA256) == 64
              and all(ch in "0123456789abcdef" for ch in course_setup.AF_SHA256))

    print(f"{FAILS} failure(s)")
    return FAILS


def test_all_cases_pass():   # pytest entry
    assert main() == 0


if __name__ == "__main__":
    sys.exit(main())
