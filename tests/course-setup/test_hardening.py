"""lib/course_setup.py, tools/release.py and the Codespace start page with unusual input: a time limit stops the whole
command, a version is read from the version line, a price list must name both prices, a student's own choice of MCP tools
survives a re-run, a release never lists a private file, and another web page cannot press the start page's buttons.
Nothing here goes online.   python -m pytest tests/course-setup/test_hardening.py"""
from __future__ import annotations

import importlib.util
import json
import os
import pathlib
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request

import pytest

ROOT = pathlib.Path(os.environ.get("MS_TEST_ROOT") or pathlib.Path(__file__).resolve().parents[2])
posix = pytest.mark.skipif(os.name == "nt", reason="POSIX process groups, symbolic links and file modes")


def load(rel, name):
    spec = importlib.util.spec_from_file_location(name, ROOT / rel)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


@pytest.fixture
def cs(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "xdg"))
    mod = load("lib/course_setup.py", "course_setup_hardening")
    mod.KEY_DIR, mod.FALLBACK_FILE = tmp_path / "keys", tmp_path / "fallback.json"
    return mod


@posix
def test_time_limit_stops_the_whole_command(cs, tmp_path):
    tool = tmp_path / "tool"
    tool.write_text(f"#!/bin/bash\n(sleep 3; touch {tmp_path}/survived) &\nsleep 30\n")
    tool.chmod(0o755)
    assert cs.sh([str(tool)], timeout=1)[0] == 124
    time.sleep(4)
    assert not (tmp_path / "survived").exists()


@pytest.mark.parametrize("out,major", [("opencode v2.4.2", 2), ("1.19.6", 1), ("v2.0.0", 2), ("2.5.0-beta.1", 2),
                                       ("warning: glibc 2.39 found\nopencode v1.18.0", 1),
                                       ("warning: node 1.2 is old\nopencode v2.4.2", 2), ("no version here", 2)])
def test_version_is_read_from_the_version_line(cs, monkeypatch, out, major):
    monkeypatch.setattr(cs, "sh", lambda *a, **k: (0, out))
    cs._OC_MAJOR = None
    assert cs.oc_major() == major


@pytest.mark.parametrize("pricing,free", [({"prompt": "0", "completion": "0"}, True), ({"prompt": 0, "completion": 0, "image": "0"}, True),
                                          ({"prompt": "0"}, False), ({"completion": "0"}, False), ({}, False), (None, False),
                                          ({"prompt": "0", "completion": "0.1"}, False), ({"prompt": "nan", "completion": "0"}, False)])
def test_free_needs_both_prices(cs, pricing, free):
    assert cs._all_zero(pricing) is free


def test_provider_listed_twice_is_refused(cs):
    doc = json.loads((ROOT / "lib/free-ai.json").read_text(encoding="utf-8"))
    assert cs.free_ai_problems(doc) == []
    doc["providers"].append(dict(doc["providers"][0]))
    assert any("twice" in p for p in cs.free_ai_problems(doc))


def test_mcp_tools_a_student_switched_on_stay_on(cs, tmp_path, monkeypatch):
    monkeypatch.setattr(cs, "free_model", lambda log=None: ("opencode/x-free", ["opencode/x-free"]))
    monkeypatch.setattr(cs, "oc_refuses_new_keys", lambda: False)
    monkeypatch.setattr(cs, "oc_major", lambda: 2)
    monkeypatch.setattr(cs, "kilo_provider", lambda: None)
    course = tmp_path / "course"
    f = cs.write_config(course, log=lambda *_: None)
    d = json.loads(f.read_text(encoding="utf-8"))
    names = list(d["mcp"])
    assert not any(d["mcp"][n]["enabled"] for n in names)
    d["mcp"][names[0]]["enabled"] = True                       # what MCP-TOOLS.txt tells the student to do
    d["mcp"][names[1]] = "damaged"
    d["mcp"]["not-ours"] = {"type": "local", "command": ["x"], "enabled": True}
    f.write_text(json.dumps(d), encoding="utf-8")
    for _ in range(2):
        cs.write_config(course, log=lambda *_: None)
    d = json.loads(f.read_text(encoding="utf-8"))
    assert [n for n in d["mcp"] if d["mcp"][n]["enabled"]] == [names[0]]
    assert cs.mcp_switched_on(course) == {names[0]}   # what the check's "MCP tools" row says
    told = (course / "MCP-TOOLS.txt").read_text(encoding="utf-8")
    assert "all switched OFF" not in told and told.count("(ON)") == 1
    assert "(ON)" in next(ln for ln in told.splitlines() if ln.split()[:1] == [names[0]])
    assert d["mcp"][names[0]]["command"] == cs.MCP_SERVERS[names[0]][0]   # only the switch is the student's
    f.write_text("{ not json", encoding="utf-8")
    assert not any(v["enabled"] for v in json.loads(cs.write_config(course, log=lambda *_: None).read_text(encoding="utf-8"))["mcp"].values())


@pytest.fixture
def release(tmp_path):
    root = tmp_path / "repo"
    for d in ("lib", "update", "tools"):
        (root / d).mkdir(parents=True)
    shutil.copy(ROOT / "tools/release.py", root / "tools/release.py")
    (root / "lib/a.py").write_text("1")
    spec = importlib.util.spec_from_file_location("release_hardening", root / "tools/release.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod, root


@pytest.mark.parametrize("name", [".env", ".env.local", "notes.txt~", "release-key.pem", "id.key"])
def test_release_refuses_a_private_file(release, name):
    mod, root = release
    assert [p.name for p in mod.pack_files()] == ["a.py"]
    (root / "lib" / name).write_text("SECRET=1")
    with pytest.raises(SystemExit):
        mod.pack_files()


@posix
def test_release_refuses_a_link(release, tmp_path):
    mod, root = release
    (tmp_path / "outside").write_text("mine")
    (root / "lib/link.txt").symlink_to(tmp_path / "outside")
    with pytest.raises(SystemExit):
        mod.pack_files()


def test_release_refuses_a_file_git_does_not_have(release):
    if not shutil.which("git"):
        pytest.skip("git is not here")
    mod, root = release
    subprocess.run(["git", "init", "-q", str(root)], check=True)
    subprocess.run(["git", "-C", str(root), "add", "lib/a.py"], check=True)
    assert [p.name for p in mod.pack_files()] == ["a.py"]
    (root / "lib/notes.txt").write_text("forgotten")
    with pytest.raises(SystemExit):
        mod.pack_files()


@pytest.mark.parametrize("version,ok", [("2026.12.22.1", True), ("1.2", True), ("..", False), ("1", False), ("1.2/../x", False), ("", False)])
def test_release_version_format(release, version, ok):
    assert bool(release[0].VERSION_OK.fullmatch(version)) is ok


@pytest.mark.skipif(not shutil.which("git"), reason="git is not here")
def test_real_pack_is_accepted():
    mod = load("tools/release.py", "release_real")
    assert "setup-mac.sh" in [p.name for p in mod.pack_files()]


@pytest.fixture
def page(tmp_path, monkeypatch):
    mark = tmp_path / "setup-running"
    mark.write_text("x")                     # the button then answers 503 "still setting up": accepted, nothing restarted
    monkeypatch.setenv("MS_SETUP_MARK", str(mark))
    monkeypatch.setenv("CODESPACE_NAME", "demo")
    monkeypatch.setenv("GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN", "app.example")
    monkeypatch.setenv("MS_STARTPAGE_PORT", "4000")
    mod = load(".devcontainer/startpage/server.py", "startpage_hardening")
    srv = mod.Server(("127.0.0.1", 0), mod.H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    yield srv.server_port
    srv.shutdown()


@pytest.mark.parametrize("headers,status", [
    ({"Sec-Fetch-Site": "same-origin"}, 503), ({"Sec-Fetch-Site": "cross-site"}, 403), ({"Sec-Fetch-Site": "same-site"}, 403),
    ({"Origin": "https://evil.example"}, 403), ({"Origin": "null"}, 403), ({"Origin": "https://demo-4000.app.example"}, 503),
    ({"Origin": "https://other-4000.app.example"}, 403), ({"Origin": "SELF"}, 503), ({}, 503)])
def test_another_page_cannot_press_the_buttons(page, headers, status):
    headers = {k: f"http://127.0.0.1:{page}" if v == "SELF" else v for k, v in headers.items()}
    req = urllib.request.Request(f"http://127.0.0.1:{page}/restart", method="POST", data=b"", headers=headers)
    with pytest.raises(urllib.error.HTTPError) as e:
        urllib.request.urlopen(req, timeout=20)
    assert e.value.code == status


def test_a_refused_release_leaves_the_version_alone(release, monkeypatch):
    pytest.importorskip("cryptography")
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    mod, root = release
    key = root.parent / "key.pem"
    key.write_bytes(rsa.generate_private_key(public_exponent=65537, key_size=2048).private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    (root / "VERSION").write_text("2026.1.1.1\n")
    (root / "lib/.env").write_text("x")
    with pytest.raises(SystemExit):
        mod.manifest("2026.1.2.1", "n", key=key, out_dir=root / "out")
    assert (root / "VERSION").read_text() == "2026.1.1.1\n"


@pytest.mark.skipif(os.name == "nt", reason="Windows closes every program of a closed window by itself")
@pytest.mark.parametrize("name", ["SIGHUP", "SIGTERM"])
def test_a_closed_window_stops_the_running_command(tmp_path, name):
    import signal, subprocess, sys, time
    pid = tmp_path / "pid"
    code = (f"import sys; sys.path.insert(0, {str(ROOT / 'lib')!r}); import course_setup as c; c.stop_with_us(); "
            f"c.sh(['sh', '-c', 'echo $$ > {pid}; exec sleep 60'])")
    p = subprocess.Popen([sys.executable, "-c", code])
    for _ in range(100):
        if pid.exists() and pid.read_text().strip():
            break
        time.sleep(0.1)
    child = int(pid.read_text())
    p.send_signal(getattr(signal, name))
    assert p.wait(10) == -getattr(signal, name)   # ended by the signal, as before
    time.sleep(0.5)
    state = subprocess.run(["ps", "-o", "stat=", "-p", str(child)], capture_output=True, text=True).stdout.strip()
    assert not state or state.startswith("Z")
