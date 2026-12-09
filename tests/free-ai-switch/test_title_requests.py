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
        env.update(HOME=str(tmp), USERPROFILE=str(tmp), XDG_CONFIG_HOME=str(tmp / ".config"),
                   XDG_DATA_HOME=str(tmp / ".local/share"), XDG_CACHE_HOME=str(tmp / ".cache"),
                   XDG_STATE_HOME=str(tmp / ".local/state"), OPENCODE_DISABLE_AUTOUPDATE="1")
        for args in (["run", "Say PONG"], ["run", "--continue", "SECOND-MSG-7Q say PONG"]):
            subprocess.run([BIN, *args], cwd=d, env=env, capture_output=True, timeout=240, stdin=subprocess.DEVNULL,
                           creationflags=HIDE)
        time.sleep(3)   # a side job may end after the answer
    finally:
        srv.kill()
    return [json.loads(ln) for ln in log.read_text(encoding="utf-8").splitlines()] if log.exists() else []


@pytest.mark.skipif(not BIN or not pathlib.Path(BIN).is_file(), reason="set MS_TEST_OPENCODE to an OpenCode 2 binary")
def test_the_add_on_saves_the_title_request(tmp_path):
    control = chat(tmp_path / "control", addon=False)
    course = chat(tmp_path / "course", addon=True)
    assert sum(r["title"] for r in control) == 1 and len(control) == 3, control   # the control shows the title request
    assert sum(r["title"] for r in course) == 0 and len(course) == 2, course
