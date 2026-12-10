"""With the course add-on, a chat on OpenCode's built-in free models spends no request on its title (d-1bdb4e).

Real OpenCode 2, its own provider pointed at the local stand-in (mock_provider.py, every request logged), so nothing
goes online. Measured 2026-12-10 with 2.4.6: a two-message chat made 3 requests without the add-on (2 answers, 1 title)
and 2 with it. The control (no add-on) must show the title request, or the test proves nothing.
  MS_TEST_OPENCODE=<path to an OpenCode 2 binary> python -m pytest tests/free-ai-switch/test_title_requests.py
"""
import json
import os
import pathlib
import shutil
import socket
import subprocess
import sys
import time

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
BIN = os.environ.get("MS_TEST_OPENCODE", "")
MODEL = "opencode/deepseek-v4.1-flash-free"
HIDE = 0x08000000 if os.name == "nt" else 0


def chat(tmp: pathlib.Path, addon: bool) -> list[dict]:
    s = socket.socket(); s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
    log = tmp / "requests.jsonl"
    srv = subprocess.Popen([sys.executable, str(ROOT / "tests/free-ai-switch/mock_provider.py"), str(port), str(log)],
                           creationflags=HIDE)
    try:
        time.sleep(1.5)
        d = tmp / "course"
        d.mkdir(parents=True)
        if addon:
            shutil.copytree(ROOT / "course-kit" / ".opencode", d / ".opencode")
        cfg = {"$schema": "https://opencode.ai/config.json", "share": "disabled", "model": MODEL, "small_model": MODEL,
               "provider": {"opencode": {"options": {"baseURL": f"http://127.0.0.1:{port}/backup/v1", "apiKey": "public"}}}}
        (d / "opencode.json").write_text(json.dumps(cfg), encoding="utf-8")
        env = {k: v for k, v in os.environ.items() if not k.endswith(("_API_KEY", "_API_TOKEN")) and "PROXY" not in k.upper()}
        env.update(PWD=str(d.resolve()), HOME=str(tmp),   # PWD: OpenCode's project folder when set (bash sets it) USERPROFILE=str(tmp), XDG_CONFIG_HOME=str(tmp / ".config"),
                   XDG_DATA_HOME=str(tmp / ".local/share"), XDG_CACHE_HOME=str(tmp / ".cache"),
                   XDG_STATE_HOME=str(tmp / ".local/state"), OPENCODE_DISABLE_AUTOUPDATE="1")
        # --standalone: without it OpenCode 2 starts (or joins) its background service on a fixed port, which outlives
        # the test and would answer the next test with this test's settings (left running 2026-12-10)
        for args in (["run", "--standalone", "Say PONG"], ["run", "--standalone", "--continue", "SECOND-MSG-7Q say PONG"]):
            subprocess.run([BIN, *args], cwd=d, env=env, capture_output=True, timeout=240, stdin=subprocess.DEVNULL,
                           creationflags=HIDE)
        time.sleep(3)   # a side job may end after the answer
    finally:
        srv.kill()
    return [json.loads(ln) for ln in log.read_text(encoding="utf-8").splitlines()] if log.exists() else []


def services() -> set[int]:
    """Process ids of OpenCode background services ("serve --service") running on this computer."""
    if os.name == "nt":
        ps = ("Get-CimInstance Win32_Process -Filter \"Name='opencode.exe'\" | "
              "Where-Object { $_.CommandLine -match 'serve --service' } | ForEach-Object { $_.ProcessId }")
        out = subprocess.run(["powershell", "-NoProfile", "-Command", ps], capture_output=True, text=True,
                             timeout=60, creationflags=HIDE).stdout
    else:
        out = subprocess.run(["pgrep", "-f", "opencode.* serve --service"], capture_output=True, text=True).stdout
    return {int(x) for x in out.split() if x.isdigit()}


@pytest.mark.skipif(not BIN or not pathlib.Path(BIN).is_file(), reason="set MS_TEST_OPENCODE to an OpenCode 2 binary")
def test_the_add_on_saves_the_title_request(tmp_path):
    before = services()
    control = chat(tmp_path / "control", addon=False)
    course = chat(tmp_path / "course", addon=True)
    left = services() - before
    for pid in left:   # stop them, so a failed run does not leave them behind either
        if os.name == "nt":
            subprocess.run(["taskkill", "/F", "/PID", str(pid)], capture_output=True, creationflags=HIDE)
        else:
            os.kill(pid, 9)
    assert not left, f"the test left OpenCode background services running: {sorted(left)}"
    assert sum(r["title"] for r in control) == 1 and len(control) == 3, control   # the control shows the title request
    assert sum(r["title"] for r in course) == 0 and len(course) == 2, course
