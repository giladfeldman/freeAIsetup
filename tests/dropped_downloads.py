"""A connection that drops part-way must not stop the setup or the update (d-74631c).

  uv run --with cryptography python tests/dropped_downloads.py [--root <folder with other versions of the scripts>]

A local web server plays GitHub and spoils the first tries of every file, in each way a bad connection does:
  cut      the connection is reset in the middle of the file (curl error 56)
  short    the connection closes before the whole file arrived (curl error 18)
  damaged  the file arrives complete, with wrong bytes
  busy     the server answers 503
  stall    half the file, then silence with the connection open (each script gives up on that after 30 s)
Each is run against the four downloaders (install.sh, install.ps1, update.sh, update.ps1), with a throw-away signing
key, stand-in setups and a throw-away folder: nothing is installed and nothing is sent. Also: a file that stays broken
still stops the install, and the next try goes on from the files already there. Plus the single downloads of
setup-mac.sh (fetch_text) and lib/course_setup.py (af_download). Must end `RESULT pass=N fail=0`.
"""
from __future__ import annotations

import argparse
import collections
import concurrent.futures
import hashlib
import http.server
import importlib.util
import os
import pathlib
import re
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

HERE = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE / "tools"))
import release  # noqa: E402

BASH = os.environ.get("FAS_BASH") or ("C:/Program Files/Git/bin/bash.exe" if os.name == "nt" else "bash")
NOWIN = getattr(subprocess, "CREATE_NO_WINDOW", 0)
passed = failed = 0


def check(name: str, ok: bool, detail: str = "") -> None:
    global passed, failed
    passed, failed = passed + bool(ok), failed + (not ok)
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else "\n     " + detail[-700:].replace("\n", "\n     ")), flush=True)


class Server:
    """Serves `root`; the first `bad` requests of every path are spoiled as `how` says (only paths matching `only`)."""

    def __init__(self, root: pathlib.Path, how: str, bad: int, only: str = ""):
        self.seen: collections.Counter = collections.Counter()
        self.asked: dict = collections.defaultdict(list)   # path -> when each request for it came
        outer = self

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a): pass

            def do_GET(self):
                path = self.path.split("?")[0]
                outer.seen[path] += 1; outer.asked[path].append(time.monotonic())
                f = root / path.lstrip("/")
                if not f.is_file():
                    return self.send_error(404)
                body = f.read_bytes()
                spoil = outer.seen[path] <= bad and re.search(only, path)
                if spoil and how == "silent":   # a blocked network: the connection opens and nothing ever comes
                    time.sleep(120); self.close_connection = True
                    return
                if spoil and how == "busy":
                    return self.send_error(503)
                if spoil and how == "damaged":
                    body = bytes(b ^ 1 for b in body)
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                if spoil and how == "stall":
                    self.wfile.write(body[: len(body) // 2]); self.wfile.flush()
                    time.sleep(120)
                    self.close_connection = True
                    return
                if spoil and how in ("cut", "short"):
                    self.wfile.write(body[: len(body) // 2]); self.wfile.flush()
                    if how == "cut":   # linger 0: close sends a reset instead of a normal end
                        self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("hh" if os.name == "nt" else "ii", 1, 0))
                        self.rfile.close(); self.wfile.close(); self.connection.close()
                    else:
                        self.connection.shutdown(socket.SHUT_WR)
                    self.close_connection = True
                    return
                self.wfile.write(body)

        self.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        self.httpd.daemon_threads = True
        self.httpd.handle_error = lambda *a: None   # a connection cut on purpose is not worth a traceback
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.httpd.server_address[1]}"
        self.sources = f"{self.base}/main/release/manifest.json|{self.base}/v{{V}}/{{P}}"


def publish(tree: pathlib.Path, srv: pathlib.Path, version: str, key: pathlib.Path) -> None:
    release.ROOT = tree
    release.manifest(version, "test", key=key, out_dir=srv / "main" / "release")
    for f in release.pack_files():
        d = srv / f"v{version}" / f.relative_to(tree)
        d.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(f, d)


def run(cmd: list, env: dict) -> tuple[int, str]:
    e = {k: v for k, v in os.environ.items() if not k.startswith("MS_") and k != "CODESPACES"}
    e.update(env, MS_NO_COUNT="1", MS_LOG_URL="http://127.0.0.1:9", MS_LOG_ENV="local", MS_TEST_NO_JOBS="1")
    p = subprocess.run([str(c) for c in cmd], env=e, stdin=subprocess.DEVNULL, capture_output=True, timeout=240, creationflags=NOWIN)
    return p.returncode, (p.stdout + p.stderr).decode("utf-8", "replace")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", type=pathlib.Path, default=HERE)
    root = ap.parse_args().root.resolve()
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="fas-drop-"))
    k = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    key = tmp / "test-key.pem"
    key.write_bytes(k.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    # a small pack: the real updaters, stand-in setups that only say they ran
    v1 = tmp / "v1"
    (v1 / "lib").mkdir(parents=True); (v1 / "guide").mkdir()
    shutil.copytree(root / "update", v1 / "update")
    (v1 / "setup-mac.sh").write_text("echo STAND-IN SETUP RAN\n", newline="\n")
    (v1 / "setup-windows.ps1").write_text("Write-Host 'STAND-IN SETUP RAN'\n")
    for n in ("a", "b", "c"):
        (v1 / "lib" / f"{n}.txt").write_text(f"file {n}\n" * 400)
    release.ROOT = v1
    release.write_public(k.public_key())
    srv = tmp / "srv"
    publish(v1, srv, "2026.1.1.1", key)
    old_pack = tmp / "old-pack"; shutil.copytree(v1, old_pack)
    for n in ("a", "b", "c"):
        (v1 / "lib" / f"{n}.txt").write_text(f"new {n}\n" * 400)
    publish(v1, srv, "2026.1.2.1", key)
    # the two installers with the test key in the place of the real one
    pem = (v1 / "update" / "pubkey.pem").read_text().strip()
    xml = (v1 / "update" / "pubkey.xml").read_text().strip()
    sh = re.sub(r"-----BEGIN PUBLIC KEY-----.*?-----END PUBLIC KEY-----", lambda m: pem, (root / "install.sh").read_text(encoding="utf-8"), flags=re.S)
    ps = re.sub(r"<RSAKeyValue>.*?</RSAKeyValue>", lambda m: xml, (root / "install.ps1").read_text(encoding="utf-8"), flags=re.S)
    (tmp / "install.sh").write_text(sh, encoding="utf-8", newline="\n")
    (tmp / "install.ps1").write_text(ps, encoding="utf-8")
    powershell = ["powershell", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File"]

    def install(kind: str, home: pathlib.Path, s: Server) -> tuple[int, str, pathlib.Path]:
        home.mkdir(parents=True, exist_ok=True)
        if kind == "install.sh":
            rc, out = run([BASH, (tmp / "install.sh").as_posix()], {"MS_UPDATE_SOURCES": s.sources, "MS_INSTALL_DIR": (home / "i").as_posix()})
            return rc, out, home / "i" / "2026.1.2.1"
        rc, out = run([*powershell, tmp / "install.ps1"], {"MS_UPDATE_SOURCES": s.sources, "LOCALAPPDATA": str(home)})
        return rc, out, home / "MetaScience" / "installer" / "2026.1.2.1"

    def update(kind: str, home: pathlib.Path, s: Server, old: pathlib.Path = old_pack) -> tuple[int, str, pathlib.Path]:
        pack = home / "MetaScience" / "pack"; shutil.copytree(old, pack)
        env = {"MS_UPDATE_SOURCES": s.sources, "MS_UPDATE_NO_SETUP": "1", "METASCIENCE_DIR": str(home / "MetaScience")}
        rc, out = run([BASH, (pack / "update/update.sh").as_posix()] if kind == "update.sh" else [*powershell, pack / "update" / "update.ps1"], env)
        return rc, out, pack

    kinds = ["install.sh", "update.sh"] + (["install.ps1", "update.ps1"] if os.name == "nt" else [])
    whole = lambda d: all((d / "lib" / f"{n}.txt").is_file() and (d / "lib" / f"{n}.txt").read_bytes() == (v1 / "lib" / f"{n}.txt").read_bytes() for n in "abc")

    def spoiled(kind: str, how: str, bad: int):
        # spoiled: the signed list, its signature and two files (every wait is real time). A damaged list is not tried
        # again: its signature refuses it.
        s = Server(srv, how, bad, "lib/[ab]" if how == "damaged" else "lib/a" if how == "stall" else "release/|lib/[ab]")
        rc, out, d = (install if kind.startswith("install") else update)(kind, tmp / f"{kind}-{how}-{bad}", s)
        ran = "STAND-IN SETUP RAN" in out if kind.startswith("install") else "updated 2026.1.1.1 -> 2026.1.2.1" in out
        # a stall is given up after about 30 s, not when the server lets go (120 s): the time between the stalled request
        # and the next one for the same file, not the whole run's (a busy computer made that 81 s, 2027-01-01)
        at = s.asked["/v2026.1.2.1/lib/a.txt"]
        gap = at[1] - at[0] if len(at) > 1 else 999
        return f"{kind}: downloads {how} {bad} time(s): goes on and finishes", ran and whole(d) and (how != "stall" or 25 < gap < 75), f"exit {rc}, next try after {gap:.0f} s\n{out}"

    def blocked(kind: str):
        bad, good = Server(srv, "silent", 99), Server(srv, "cut", 0)
        both = Server(srv, "cut", 0); both.sources = bad.sources + ";" + good.sources
        rc, out, d = (install if kind.startswith("install") else update)(kind, tmp / f"{kind}-blocked", both)
        m = "/main/release/manifest.json"
        return [(f"{kind}: a blocked first source: 2 tries, then the second source", bad.seen[m] == 2 and good.seen[m] == 1 and whole(d), f"exit {rc} {dict(bad.seen)} {dict(good.seen)}\n{out}")]

    def folder_update(kind: str):
        home = tmp / f"{kind}-folder"; old = tmp / f"{kind}-folder-pack"; shutil.copytree(old_pack, old)
        (old / "lib" / "a.txt").unlink(); (old / "lib" / "a.txt" / "x").mkdir(parents=True); (old / "lib" / "b.txt").write_text("damaged here")
        s = Server(srv, "cut", 0)
        rc, out, d = update(kind, home, s, old)
        return [(f"{kind}: a folder in a file's place and a damaged file are repaired", "updated 2026.1.1.1 -> 2026.1.2.1" in out and whole(d), f"exit {rc}\n{out}")]

    def stays_damaged(kind: str):
        s = Server(srv, "damaged", 99, "lib/c.txt")
        rc, out, d = (install if kind.startswith("install") else update)(kind, tmp / f"{kind}-damaged", s)
        new = (v1 / "lib" / "c.txt").read_bytes(); f = d / "lib" / "c.txt"
        bad = f.is_file() and f.read_bytes() != (new if kind.startswith("install") else (old_pack / "lib" / "c.txt").read_bytes())
        return [(f"{kind}: a file that stays damaged: 5 tries, refused, not saved, nothing runs", s.seen["/v2026.1.2.1/lib/c.txt"] == 5 and not bad and "STAND-IN" not in out and "updated 2026" not in out, f"exit {rc} {dict(s.seen)}\n{out}")]

    def broken_update(kind: str):
        s = Server(srv, "cut", 99, "lib/c.txt")
        rc, out, d = update(kind, tmp / f"{kind}-broken", s)
        return [(f"{kind}: a file that stays broken: 5 tries, says NOT applied, the pack is untouched",
                 s.seen["/v2026.1.2.1/lib/c.txt"] == 5 and rc != 0 and "NOT applied" in out and (d / "VERSION").read_text().strip() == "2026.1.1.1"
                 and (d / "lib" / "a.txt").read_text().startswith("file a"), f"exit {rc} {dict(s.seen)}\n{out}")]

    def broken_then_again(kind: str):
        home = tmp / f"{kind}-again"
        s = Server(srv, "cut", 99, "lib/c.txt")
        rc, out, d = install(kind, home, s)
        res = [(f"{kind}: a file that stays broken: 5 tries, then stops, the setup does not run",
                s.seen["/v2026.1.2.1/lib/c.txt"] == 5 and "STAND-IN" not in out and "Download stopped" in out, f"{dict(s.seen)}\n{out}")]
        (d / "lib" / "not-listed.txt").write_text("x"); (d / "lib" / "a.txt").write_text("damaged here")
        if (d / "VERSION").exists():
            (d / "VERSION").unlink()
        (d / "VERSION" / "x").mkdir(parents=True)   # a folder where a file belongs
        s2 = Server(srv, "cut", 0)
        rc, out, d = install(kind, home, s2)
        res.append((f"{kind}: the next try keeps good files, repairs a damaged one and a folder in a file's place, removes an unlisted one",
                    "STAND-IN SETUP RAN" in out and whole(d) and (d / "VERSION").is_file() and not (d / "lib" / "not-listed.txt").exists()
                    and s2.seen["/v2026.1.2.1/lib/b.txt"] == 0 and s2.seen["/v2026.1.2.1/lib/a.txt"] == 1, f"{dict(s2.seen)}\n{out}"))
        return res

    with concurrent.futures.ThreadPoolExecutor(4) as ex:   # mostly waiting, so four at a time
        jobs = [ex.submit(spoiled, kind, how, bad) for kind in kinds for how, bad in (("cut", 0), ("cut", 1), ("cut", 2), ("short", 1), ("damaged", 1), ("busy", 1), ("stall", 1))]
        again = [ex.submit(broken_then_again if kind.startswith("install") else broken_update, kind) for kind in kinds]
        again += [ex.submit(f, kind) for f in (stays_damaged, blocked) for kind in kinds] + [ex.submit(folder_update, kind) for kind in kinds if kind.startswith("update")]
        for j in jobs:
            check(*j.result())
        for j in again:
            for r in j.result():
                check(*r)

    # setup-mac.sh: the single small downloads with no other source (Homebrew's installer, R's list, Node.js' checksums)
    text = (root / "setup-mac.sh").read_text(encoding="utf-8")
    m = re.search(r"^fetch_text\(\) \{.*?^\}", text, re.S | re.M)
    (tmp / "f.sh").write_text((m.group(0) if m else "fetch_text() { curl -fsSL -m 60 \"$1\" 2>/dev/null; }") + '\nLOG_FILE=/dev/null\nfetch_text "$1"\n', newline="\n")
    for how in ("cut", "short", "busy"):
        s = Server(srv, how, 1)
        rc, out = run([BASH, (tmp / "f.sh").as_posix(), f"{s.base}/v2026.1.2.1/lib/a.txt"], {})
        check(f"setup-mac.sh fetch_text: {how} once: the whole text, once", rc == 0 and out.replace("\r", "").strip() == (v1 / "lib/a.txt").read_text().strip(), f"exit {rc} {out[:200]}")
    s = Server(srv, "cut", 99)
    rc, out = run([BASH, (tmp / "f.sh").as_posix(), f"{s.base}/v2026.1.2.1/lib/a.txt"], {})
    check("setup-mac.sh fetch_text: stays broken: fails and prints nothing", rc != 0 and not out.strip() and s.seen["/v2026.1.2.1/lib/a.txt"] == 3, f"exit {rc} {dict(s.seen)} {out[:200]}")
    single = [ln for ln in text.splitlines() if re.search(r'="\$\(curl -fsSL', ln) and not re.search(r"\|\| continue|fetch_text|body=", ln)]
    check("setup-mac.sh: no page read into a variable with one try and no second source", not single, "\n".join(single))

    # lib/course_setup.py: the optional skills' archive
    sys.path.insert(0, str(root / "lib"))
    spec = importlib.util.spec_from_file_location("course_setup_under_test", root / "lib" / "course_setup.py")
    cs = importlib.util.module_from_spec(spec); sys.modules[spec.name] = cs; spec.loader.exec_module(cs)
    f = srv / "v2026.1.2.1/lib/a.txt"; want = hashlib.sha256(f.read_bytes()).hexdigest()
    for how in ("cut", "short", "damaged", "busy"):
        s = Server(srv, how, 1)
        ok, why = cs.af_download(tmp / "af.bin", f"{s.base}/v2026.1.2.1/lib/a.txt", want, 20)
        check(f"course_setup.py af_download: {how} once: arrives", ok and (tmp / "af.bin").read_bytes() == f.read_bytes(), why)
    s = Server(srv, "damaged", 99)
    ok, why = cs.af_download(tmp / "af2.bin", f"{s.base}/v2026.1.2.1/lib/a.txt", want, 20)
    check("course_setup.py af_download: stays damaged: refused, no file left", not ok and "checksum" in why and not (tmp / "af2.bin").exists(), why)

    shutil.rmtree(tmp, ignore_errors=True)
    print(f"RESULT pass={passed} fail={failed}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
