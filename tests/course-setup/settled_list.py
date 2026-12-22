"""The models one running OpenCode 2 server offers once its list has settled (used by the course-setup tests).

A fresh OpenCode 2 fills its model list in the background: for the first 20-40 seconds on a slow connection it shows
only part of it, or providers the course settings switch off, and a provider from the settings file is missing
(measured 2026-12-22, 2.4.2 and 2.6.6 alike). "opencode models --standalone" starts a new server each time and often
prints that unfinished list, so it can be asked 15 times and be wrong 15 times. Here one server keeps running and is
asked until the caller's sign that the list is complete is there and three answers in a row are the same.
"""
from __future__ import annotations

import os
import pathlib
import secrets
import socket
import subprocess
import tempfile
import time
from typing import Callable

HIDDEN = 0x08000000 if os.name == "nt" else 0


def settled_models(binary: pathlib.Path | str, folder: pathlib.Path, env: dict,
                   ready: Callable[[list[str]], bool], limit: float = 180) -> list[str]:
    """The settled list ("provider/model" names), or [] when it never became ready within `limit` seconds."""
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    # the server wants a password; without one it makes up its own and prints it
    word = secrets.token_hex(8)
    env = {**env, "PWD": str(folder), "OPENCODE_PASSWORD": word, "OPENCODE_SERVER_PASSWORD": word}
    with tempfile.TemporaryFile() as sink:
        p = subprocess.Popen([str(binary), "serve", "--port", str(port), "--hostname", "127.0.0.1"], cwd=folder, env=env,
                             stdout=sink, stderr=sink, stdin=subprocess.DEVNULL, creationflags=HIDDEN)
        try:
            end, last, same = time.time() + limit, None, 0
            while time.time() < end and p.poll() is None:
                try:
                    r = subprocess.run([str(binary), "models", "--server", f"http://127.0.0.1:{port}"], cwd=folder, env=env,
                                       capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=60,
                                       stdin=subprocess.DEVNULL, creationflags=HIDDEN)
                except subprocess.TimeoutExpired:
                    continue
                now = sorted(x.strip() for x in r.stdout.splitlines() if "/" in x and " " not in x.strip())
                if r.returncode == 0 and now and ready(now):
                    same = same + 1 if now == last else 1
                    last = now
                    if same == 3:
                        return now
                else:
                    last, same = None, 0
                time.sleep(2)
            return []
        finally:
            if os.name == "nt":
                subprocess.run(["taskkill", "/T", "/F", "/PID", str(p.pid)], capture_output=True, creationflags=HIDDEN)
            else:
                p.kill()
            p.wait(timeout=30)
