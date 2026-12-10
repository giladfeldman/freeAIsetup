"""Two production failures of 2026-11-30 (release 2026.11.25.1), each tested as a class, not as the one case:

A. A path with letters outside English, written into an OpenCode settings file. OpenCode fills in "{file:...}" in the
   raw text before it reads the JSON, so an escaped name (C:/Users/\\u6bb5...) points nowhere and every OpenCode command
   stops ("bad file reference"). Members: the course opencode.json (key references), the temporary settings used to
   list OpenRouter's models, and the student's own global settings that the course edits (their own references).
B. A proxy setting that OpenCode follows but where nothing answers (a VPN app switched off): the AI step's fix named
   the internet in general. Members: HTTPS_PROXY, HTTP_PROXY, lower-case forms, ALL_PROXY, a proxy with a login,
   a proxy that answers (no false alarm), no proxy at all.

  python -m pytest tests/course-setup/test_names_and_proxy.py
MS_TEST_COURSE_SETUP=<path to another course_setup.py> runs the same tests against that file (watch them fail on the
code before the fix). MS_TEST_REAL_OPENCODE=1 adds one run of the real OpenCode on this computer (goes online once).
"""
from __future__ import annotations

import importlib.util
import json
import os
import pathlib
import re
import shutil
import socket
import subprocess
import sys

import pytest

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from test_v2_config import CS_PATH, OR_FREE, PONG, FakeOpenCode  # noqa: E402

NAMES = ["段启淳", "Jürgen Müller", "José", "Ølstad"]


@pytest.fixture
def cs(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "xdg"))
    for v in ("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"):
        monkeypatch.delenv(v, raising=False)
    spec = importlib.util.spec_from_file_location("course_setup_names", CS_PATH)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    mod.FALLBACK_FILE = tmp_path / "fallback.json"
    if hasattr(mod, "openrouter_free_models"):
        monkeypatch.setattr(mod, "openrouter_free_models", lambda timeout=60: dict(OR_FREE))
    return mod


def _key(cs, tmp_path, name):
    cs.KEY_DIR = tmp_path / "Users" / name / ".config" / "metascience" / "keys"
    cs.KEY_DIR.mkdir(parents=True)
    (cs.KEY_DIR / "openrouter.key").write_text("sk-or-v1-test", encoding="utf-8")
    return (cs.KEY_DIR / "openrouter.key").as_posix()


# ------------------------------------------------------------------ A. names in OpenCode settings
@pytest.mark.parametrize("name", NAMES)
def test_course_settings_name_the_key_file_as_it_is(cs, monkeypatch, tmp_path, name):
    key = _key(cs, tmp_path, name)
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    text = cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8")
    assert "{file:" + key + "}" in text          # the raw text OpenCode reads names the real file
    assert "\\u" not in text
    json.loads(text)                               # and it is still JSON


@pytest.mark.parametrize("name", NAMES)
def test_model_list_settings_name_the_key_file_as_it_is(cs, monkeypatch, tmp_path, name):
    key = _key(cs, tmp_path, name)
    monkeypatch.setattr(cs, "openrouter_free_models", lambda timeout=60: {})
    seen = []
    fake = FakeOpenCode(listed=["openrouter/x/y:free"])

    def spy(cmd, cwd=None, timeout=120, stop_on=()):
        if cwd is not None and (pathlib.Path(cwd) / "opencode.json").is_file():
            seen.append((pathlib.Path(cwd) / "opencode.json").read_text(encoding="utf-8"))
        return fake(cmd, cwd, timeout, stop_on)
    monkeypatch.setattr(cs, "sh", spy)
    cs.openrouter_free_list(tmp_path / "course", "{file:" + key + "}", log=lambda m: None)
    assert seen and all("{file:" + key + "}" in t and "\\u" not in t for t in seen)


@pytest.mark.parametrize("name", NAMES)
def test_students_own_global_settings_keep_their_names(cs, tmp_path, name):
    g = tmp_path / "xdg" / "opencode" / "opencode.json"
    g.parent.mkdir(parents=True)
    own = "{file:C:/Users/" + name + "/my.key}"
    g.write_text(json.dumps({"provider": {"x": {"options": {"apiKey": own}}}}, ensure_ascii=False), encoding="utf-8")
    assert cs.set_global_update(log=lambda m: None) is True
    text = g.read_text(encoding="utf-8")
    assert own in text and "\\u" not in text


@pytest.mark.skipif(os.environ.get("MS_TEST_REAL_OPENCODE") != "1" or not shutil.which("opencode"),
                    reason="set MS_TEST_REAL_OPENCODE=1 to run the real OpenCode once (goes online)")
def test_real_opencode_reads_the_key_through_a_chinese_folder(cs, monkeypatch, tmp_path):
    _key(cs, tmp_path, NAMES[0])
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    course = tmp_path / "course"
    cs.write_config(course, log=lambda m: None)
    env = dict(os.environ, XDG_CONFIG_HOME=str(tmp_path / "xdg-real"), OPENCODE_DISABLE_AUTOUPDATE="1",
               PWD=str(course.resolve()))   # OpenCode's project folder when set (bash sets it to where pytest ran)
    oc = shutil.which("opencode")
    ver = subprocess.run([oc, "--version"], capture_output=True, text=True, timeout=60).stdout
    major = int(m.group(1)) if (m := re.search(r"(\d+)\.\d+", ver)) else 0
    # OpenCode 2: "models <provider>" only prints the help (which has no error in it: an empty pass), and without
    # --standalone the call joins a background service that another run may have started with its own settings
    args = ["models", "--standalone"] if major >= 2 else ["models", "openrouter"]
    r = subprocess.run([oc, *args], cwd=course, env=env, capture_output=True,
                       text=True, encoding="utf-8", errors="replace", timeout=180)
    out = r.stdout + r.stderr
    assert r.returncode == 0 and "USAGE" not in out, f"OpenCode {ver.strip()} did not list models: {out[-500:]}"
    assert "bad file reference" not in out and "does not exist" not in out, out[-500:]


# ------------------------------------------------------------------ B. a proxy that does not answer
def _closed_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
    return port


CONNECT_FAIL = "Error: Cannot connect to API: ECONNREFUSED: Unable to connect. Is the computer able to access the url?"


@pytest.mark.parametrize("var, form", [
    ("HTTPS_PROXY", "http://127.0.0.1:{p}"), ("HTTP_PROXY", "http://127.0.0.1:{p}"),
    ("https_proxy", "127.0.0.1:{p}"), ("ALL_PROXY", "http://127.0.0.1:{p}"),
    ("HTTPS_PROXY", "http://student:secret@127.0.0.1:{p}"),
])
def test_dead_proxy_is_named_in_the_fix(cs, monkeypatch, var, form):
    port = _closed_port()
    monkeypatch.setenv(var, form.format(p=port))
    hint = cs.ai_hint(CONNECT_FAIL, False)
    assert var.upper() in hint and f"127.0.0.1:{port}" in hint and "nothing answers" in hint
    assert "secret" not in hint and "student" not in hint     # a proxy login never reaches the report


def test_answering_proxy_gives_the_general_fix(cs, monkeypatch):
    srv = socket.socket(); srv.bind(("127.0.0.1", 0)); srv.listen(1)
    try:
        monkeypatch.setenv("HTTPS_PROXY", f"http://127.0.0.1:{srv.getsockname()[1]}")
        hint = cs.ai_hint(CONNECT_FAIL, False)
    finally:
        srv.close()
    assert "could not reach its AI service" in hint and "nothing answers" not in hint


def test_no_proxy_gives_the_general_fix(cs):
    assert "could not reach its AI service" in cs.ai_hint(CONNECT_FAIL, False)


def test_other_failures_never_blame_the_proxy(cs, monkeypatch):
    monkeypatch.setenv("HTTPS_PROXY", f"http://127.0.0.1:{_closed_port()}")
    assert "nothing answers" not in cs.ai_hint("HTTP 429 Too Many Requests", False)
