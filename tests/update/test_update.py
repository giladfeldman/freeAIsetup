"""End-to-end test of the pack updater against a local web server that plays the role of GitHub.

  uv run --with cryptography python tests/update/test_update.py            (Windows: update.ps1)
  uv run --with cryptography python tests/update/test_update.py --shell    (Mac/Linux: update.sh)

Uses a throw-away signing key, never the real one. Each case prints PASS/FAIL; exit code = number of failures.
Cases: v1 -> v2 update (changed, added and removed files) · already up to date · bad signature refused ·
tampered file refused (checksum) · no network = quiet no-op · rollback · unsafe path refused.
"""
from __future__ import annotations

import argparse
import functools
import http.server
import os
import pathlib
import shutil
import socketserver
import subprocess
import sys
import tempfile
import threading

REPO = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "tools"))
import release  # noqa: E402

from cryptography.hazmat.primitives import serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric import rsa  # noqa: E402

FAILS: list[str] = []


def check(name: str, ok: bool, detail: str = "") -> None:
    print(("PASS  " if ok else "FAIL  ") + name + (f"   ({detail})" if detail and not ok else ""))
    if not ok:
        FAILS.append(name)


def make_tree(dst: pathlib.Path, key: pathlib.Path) -> None:
    for item in release.PACK:
        src = REPO / item
        if src.is_dir():
            shutil.copytree(src, dst / item, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
        elif src.exists():
            shutil.copy2(src, dst / item)
    (dst / "VERSION").write_text("0\n")


def publish(tree: pathlib.Path, srv: pathlib.Path, version: str, key: pathlib.Path) -> None:
    """Sign `tree` as `version` and lay it out like GitHub: main/release/manifest.* + v<version>/<files>."""
    release.ROOT = tree
    release.manifest(version, f"test {version}", key=key, out_dir=srv / "main" / "release")
    vdir = srv / f"v{version}"
    for f in release.pack_files():
        d = vdir / f.relative_to(tree)
        d.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(f, d)


REQUESTS: list = []


def serve(root: pathlib.Path) -> tuple[socketserver.TCPServer, int]:
    h = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(root))
    h.log_message = lambda *a, **k: REQUESTS.append(a[1] if len(a) > 1 else "")   # every request the updater made
    httpd = socketserver.TCPServer(("127.0.0.1", 0), h)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd, httpd.server_address[1]


def run_updater(pack: pathlib.Path, home: pathlib.Path, sources: str, shell: bool, *args: str, env_extra: dict | None = None) -> subprocess.CompletedProcess:
    env = dict(os.environ, MS_UPDATE_SOURCES=sources, MS_UPDATE_NO_SETUP="1", METASCIENCE_DIR=str(home / "MetaScience"),
               MS_TEST_NO_JOBS="1")                       # never this computer's scheduled tasks
    env.pop("CODESPACES", None)
    for k, v in (env_extra or {}).items():
        if v is None:
            env.pop(k, None)
        else:
            env[k] = v
    if shell:
        cmd = [os.environ.get("FAS_BASH", "bash"), (pack / "update" / "update.sh").as_posix(), *args]
    else:
        cmd = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(pack / "update" / "update.ps1"), *args]
    return subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=300)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--shell", action="store_true", help="test update.sh instead of update.ps1")
    a = ap.parse_args()
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="fas-upd-"))
    key = tmp / "test-key.pem"
    k = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    key.write_bytes(k.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))

    # v1 = the pack as it is now, with the TEST public key
    v1 = tmp / "v1"; v1.mkdir()
    make_tree(v1, key)
    release.ROOT = v1
    release.write_public(k.public_key())
    srv = tmp / "srv"
    publish(v1, srv, "2026.1.1.1", key)
    home = tmp / "home"; pack = home / "MetaScience" / "pack"   # the installed pack
    shutil.copytree(v1, pack)
    httpd, port = serve(srv)
    base = f"http://127.0.0.1:{port}"
    sources = f"{base}/main/release/manifest.json|{base}/v{{V}}/{{P}}"
    shell = a.shell

    r = run_updater(pack, home, sources, shell)
    check("same version = up to date", "up to date" in (r.stdout + r.stderr), r.stdout + r.stderr)

    # 2026-11-24: an updater from before then copied a new version in from its background run, and that version's
    # setup did nothing (it only removed the old daily task). The next update by hand must bring the tools up to date,
    # even though the pack's version is already the newest.
    state = home / "MetaScience"
    (state / "installed.tsv").write_text("core\tpack\tx\n")      # a computer the setup installed on
    r = run_updater(pack, home, sources, shell)
    out = r.stdout + r.stderr
    check("same version, tools not yet updated (no applied-version.txt): runs the setup", "running the setup now" in out and "setup re-run skipped" in out, out)
    (state / "applied-version.txt").write_text("2026.1.0.1\n")
    r = run_updater(pack, home, sources, shell)
    check("same version, applied version older: runs the setup", "running the setup now" in (r.stdout + r.stderr), r.stdout + r.stderr)
    (state / "applied-version.txt").write_text("2026.1.1.1\n")
    r = run_updater(pack, home, sources, shell)
    check("same version, applied version current: up to date, no setup", "up to date" in (r.stdout + r.stderr) and "running the setup" not in (r.stdout + r.stderr), r.stdout + r.stderr)
    (state / "installed.tsv").unlink(); (state / "applied-version.txt").unlink()
    (state / "applied-version.txt").write_text("2026.1.0.1\n")
    r = run_updater(pack, home, sources, shell)
    check("no installed.tsv (never installed here): up to date, no setup run",   # "up to date": the updater did run
          "up to date" in (r.stdout + r.stderr) and "running the setup" not in (r.stdout + r.stderr), r.stdout + r.stderr)
    (state / "applied-version.txt").unlink()

    # d-4de127, as a class: every place the updater runs the setup gives the setup's exit code back (catch-up with a
    # source, catch-up with no source reachable, and after a real update, below), and the catch-up runs also when no
    # source answers. A stand-in setup that fails (exit 3) is put in the pack; the real one is put back after.
    setup_name = "setup-mac.sh" if shell else "setup-windows.ps1"
    real_setup = (pack / setup_name).read_bytes()
    (pack / setup_name).write_text("exit 3\n" if shell else "param([switch]$Yes, [switch]$FromUpdate)\nexit 3\n")
    (state / "installed.tsv").write_text("core\tpack\tx\n")
    run_setup = {"MS_UPDATE_NO_SETUP": None}
    r = run_updater(pack, home, sources, shell, env_extra=run_setup)
    check("catch-up: the setup's failure (exit 3) is the updater's exit code", r.returncode == 3, f"exit {r.returncode} " + r.stdout + r.stderr)
    r = run_updater(pack, home, "http://127.0.0.1:9/main/release/manifest.json|http://127.0.0.1:9/v{V}/{P}", shell, env_extra=run_setup)
    out = r.stdout + r.stderr
    check("catch-up with no update source reachable: the setup still runs, its exit code given back",
          "running the setup now" in out and r.returncode == 3, f"exit {r.returncode} " + out)
    (state / "applied-version.txt").write_text("2026.1.1.1\n")
    r = run_updater(pack, home, "http://127.0.0.1:9/main/release/manifest.json|http://127.0.0.1:9/v{V}/{P}", shell, env_extra=run_setup)
    check("no source reachable, tools up to date: nothing runs, exit 0", r.returncode == 0 and "running the setup" not in (r.stdout + r.stderr), r.stdout + r.stderr)
    (pack / setup_name).write_bytes(real_setup)
    (state / "installed.tsv").unlink(); (state / "applied-version.txt").unlink()

    # v2: one file changed, one added, one removed
    v2 = tmp / "v2"; shutil.copytree(v1, v2)
    (v2 / "course-kit" / "prompts").mkdir(parents=True, exist_ok=True)
    (v2 / "course-kit" / "prompts" / "week2.md").write_text("new prompt for week 2\n")
    (v2 / "lib" / "course_setup.py").write_text((v2 / "lib" / "course_setup.py").read_text(encoding="utf-8") + "\n# v2\n", encoding="utf-8")
    victim = sorted((v2 / "guide").glob("*"))[0]
    victim.unlink()
    publish(v2, srv, "2026.1.2.1", key)
    # the old daily task's own call (-Auto / --auto, not in a Codespace): an update is waiting, yet nothing is
    # downloaded or installed in the background any more
    # (Not only "nothing installed": the old updater also installed nothing while OpenCode was open, which made this
    # check pass on the old code on a machine running OpenCode. It must not even contact the release server.)
    REQUESTS.clear()
    r = run_updater(pack, home, sources, shell, "--auto" if shell else "-Auto")
    check("old background call (-Auto): contacts nothing, installs nothing although an update waits",
          r.returncode == 0 and not REQUESTS and (pack / "VERSION").read_text().strip() == "2026.1.1.1"
          and not (home / "MetaScience" / "pack-previous").exists(), f"requests: {REQUESTS} " + r.stdout + r.stderr)
    log = (home / "MetaScience" / "update-log.txt").read_text(encoding="utf-8-sig", errors="replace").replace("﻿", "")
    # the old updater, with OpenCode open, also contacted nothing: it wrote "waits: OpenCode or RStudio is open"
    check("old background call (-Auto): goes to the removal of the old daily check (test mode)",
          "old daily update" in log.splitlines()[-1] and "not touched" in log.splitlines()[-1], log[-400:].encode("ascii", "replace").decode())
    if not shell:
        # Sol 2026-11-24 (finding 7): with the task already gone, schtasks' stderr under 'Stop' ended the script with
        # an error. A task name that cannot exist is deleted for real here (nothing of this computer is touched).
        r = run_updater(pack, home, sources, shell, "-Auto",
                        env_extra={"MS_TEST_NO_JOBS": None, "MS_TEST_TASK_NAME": "freeaisetup-test-no-such-task-7f3c"})
        log = (home / "MetaScience" / "update-log.txt").read_text(encoding="utf-8-sig", errors="replace")
        check("old background call (-Auto), task already gone: no error, says so",
              r.returncode == 0 and "not found or could not be removed" in log.splitlines()[-1],
              (r.stdout + r.stderr + log[-300:]).encode("ascii", "replace").decode())
    r = run_updater(pack, home, sources, shell)
    out = r.stdout + r.stderr
    check("update v1 -> v2 applied", (pack / "VERSION").read_text().strip() == "2026.1.2.1", out)
    check("added file arrived", (pack / "course-kit" / "prompts" / "week2.md").is_file(), out)
    check("changed file updated", (pack / "lib" / "course_setup.py").read_text(encoding="utf-8").endswith("# v2\n"), out)
    check("removed file gone", not (pack / "guide" / victim.name).exists(), out)
    check("previous version kept", (home / "MetaScience" / "pack-previous" / "VERSION").read_text().strip() == "2026.1.1.1", out)

    # bad signature: v3 manifest edited after signing
    v3 = tmp / "v3"; shutil.copytree(v2, v3)
    (v3 / "lib" / "course_setup.py").write_text("print('evil')\n")
    publish(v3, srv, "2026.1.3.1", key)
    m = srv / "main" / "release" / "manifest.json"
    m.write_text(m.read_text(encoding="utf-8").replace("test 2026.1.3.1", "test 2026.1.3.1 tampered"), encoding="utf-8")
    r = run_updater(pack, home, sources, shell)
    check("tampered manifest refused", (pack / "VERSION").read_text().strip() == "2026.1.2.1" and "REFUSED" in (r.stdout + r.stderr), r.stdout + r.stderr)

    # valid signature, but a served file differs from the manifest
    publish(v3, srv, "2026.1.3.1", key)
    (srv / "v2026.1.3.1" / "lib" / "course_setup.py").write_text("print('swapped on the server')\n")
    r = run_updater(pack, home, sources, shell)
    check("swapped file refused (checksum)", (pack / "VERSION").read_text().strip() == "2026.1.2.1"
          and "checksum" in (r.stdout + r.stderr), r.stdout + r.stderr)
    check("pack untouched after refusal", (pack / "lib" / "course_setup.py").read_text(encoding="utf-8").endswith("# v2\n"))

    # signed by a different key
    other = tmp / "other.pem"
    k2 = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    other.write_bytes(k2.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    publish(v3, srv, "2026.1.4.1", other)
    r = run_updater(pack, home, sources, shell)
    check("wrong signing key refused", (pack / "VERSION").read_text().strip() == "2026.1.2.1", r.stdout + r.stderr)

    # no network
    r = run_updater(pack, home, "http://127.0.0.1:9/main/release/manifest.json|http://127.0.0.1:9/v{V}/{P}", shell)
    check("no network = quiet no-op", r.returncode == 0 and (pack / "VERSION").read_text().strip() == "2026.1.2.1", r.stdout + r.stderr)

    # Sol review 2026-11-24: a rollback to a version from before 2026-11-24 brought back the setup that adds the daily
    # background update job. Each of the three markers of that old code is refused on its own.
    prev = home / "MetaScience" / "pack-previous"
    for f, marker in (("setup-windows.ps1", "  $code = Run-Native 'schtasks.exe' @('/create', '/tn', \"`\"$UpdateTask`\"\", '/xml')\n"),
                      ("setup-mac.sh", '    launchctl unload "$plist"; launchctl load "$plist"\n'),
                      ("setup-mac.sh", "( crontab -l; echo \"30 12 * * * bash '$upd' --auto # freeaisetup-update\" ) | crontab -\n")):
        keep = (prev / f).read_bytes()
        (prev / f).write_bytes(keep + marker.encode())
        r = run_updater(pack, home, sources, shell, "--rollback" if shell else "-Rollback")
        (prev / f).write_bytes(keep)
        check(f"rollback to a version that adds the daily job ({f}: {marker.strip()[:30]}) is refused",
              r.returncode != 0 and (pack / "VERSION").read_text().strip() == "2026.1.2.1"
              and "would add the daily background update" in (r.stdout + r.stderr), r.stdout + r.stderr)

    # the copy for a rollback, or the new files, cannot be written (review 2027-01-02): the pack and the older copy stay
    # whole. A file another program holds open plays the full disk, which only Windows refuses.
    if os.name == "nt":
        def files(d):
            return {p.relative_to(d).as_posix(): p.read_bytes() for p in d.rglob("*") if p.is_file()}
        v4 = tmp / "v4"; shutil.copytree(v2, v4)
        (v4 / "lib" / "course_setup.py").write_text((v4 / "lib" / "course_setup.py").read_text(encoding="utf-8") + "# v4\n", encoding="utf-8")
        publish(v4, srv, "2026.1.4.2", key)
        pack_before, prev_before = files(pack), files(prev)
        aside = home / "MetaScience" / "pack-previous.tmp"
        with open(aside, "w"):
            r = run_updater(pack, home, sources, shell)
        check("rollback copy cannot be written: nothing applied, pack and older copy whole",
              r.returncode != 0 and "could not be kept" in (r.stdout + r.stderr) and files(pack) == pack_before
              and files(prev) == prev_before, f"exit {r.returncode} " + r.stdout + r.stderr)
        aside.unlink(missing_ok=True)
        if not shell:
            import ctypes
            k32 = ctypes.WinDLL("kernel32", use_last_error=True)
            k32.CreateFileW.restype = ctypes.c_void_p
            k32.CloseHandle.argtypes = [ctypes.c_void_p]
            h = k32.CreateFileW(str(pack / "lib" / "course_setup.py"), 0x80000000, 1, None, 3, 0, None)   # others may only read
            try:
                r = run_updater(pack, home, sources, shell)
            finally:
                k32.CloseHandle(h)
            check("a new file cannot be written: the current version is put back whole",
                  r.returncode != 0 and "was put back" in (r.stdout + r.stderr) and files(pack) == pack_before,
                  f"exit {r.returncode} " + r.stdout + r.stderr)
            shutil.rmtree(prev); shutil.copytree(v1, prev)   # the older copy again, for the rollback below

    # rollback
    r = run_updater(pack, home, sources, shell, "--rollback" if shell else "-Rollback")
    check("rollback restores v1", (pack / "VERSION").read_text().strip() == "2026.1.1.1"
          and not (pack / "course-kit" / "prompts" / "week2.md").exists(), r.stdout + r.stderr)

    # d-4de127, the last member: after a real update the new pack's setup runs; a v3 whose setup fails (exit 3)
    v3 = tmp / "v3-failing-setup"; shutil.copytree(v1, v3)
    (v3 / setup_name).write_text("exit 3\n" if shell else "param([switch]$Yes, [switch]$FromUpdate)\nexit 3\n")
    publish(v3, srv, "2026.1.5.1", key)
    r = run_updater(pack, home, sources, shell, env_extra=run_setup)
    check("after a real update: the new setup's failure (exit 3) is the updater's exit code",
          (pack / "VERSION").read_text().strip() == "2026.1.5.1" and r.returncode == 3, f"exit {r.returncode} " + r.stdout + r.stderr)

    httpd.shutdown()
    print(f"\n{len(FAILS)} failure(s)" + (": " + ", ".join(FAILS) if FAILS else ""))
    shutil.rmtree(tmp, ignore_errors=True)
    return len(FAILS)


if __name__ == "__main__":
    sys.exit(main())
