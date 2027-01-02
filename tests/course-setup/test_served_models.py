"""The model list when OpenCode refuses to give it directly (d-8a2556).

OpenCode 2.7.0 gives its add-ons 5 seconds and then ends "models --standalone" with an error, so on a busy computer the
setup saw no model at all. The setup then starts an OpenCode server of its own, asks it until the list holds the
provider, and stops it. The stand-in below is a real program on PATH, so the start, the password and the stop are real.
"""
import importlib.util
import os
import pathlib
import shutil
import socket
import subprocess
import sys
import time

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
REFUSAL = "No plugins were active in C:/x after 5s, so the result would be incomplete"
FAKE = r'''
import os, pathlib, socket, sys, time
box = pathlib.Path(__file__).parent
args = sys.argv[1:]
mode = (box / "mode").read_text()
with open(box / "calls", "a") as f:
    f.write(" ".join(args) + "\n")
if args[0] == "--version":
    print("1.19.6" if mode == "old" else "opencode v2.7.0")
elif args[0] == "serve":
    if mode == "dead":
        sys.exit(3)
    s = socket.socket()
    s.bind(("127.0.0.1", int(args[args.index("--port") + 1])))
    s.listen()
    (box / "serve").write_text(args[args.index("--hostname") + 1] + " " + args[args.index("--port") + 1]
                               + " " + os.environ.get("OPENCODE_PASSWORD", ""))
    time.sleep(120)
elif args[0] == "models" and "--server" in args:
    up = (box / "serve").read_text().split() if (box / "serve").exists() else ["", "", ""]
    if os.environ.get("OPENCODE_PASSWORD") != up[2] or not args[-1].endswith(":" + up[1]):
        sys.exit("refused: wrong address or password")
    n = int((box / "n").read_text()) + 1 if (box / "n").exists() else 1
    (box / "n").write_text(str(n))
    if n == 1:
        sys.exit("not ready")
    print("openrouter/some/model")          # the second answer lacks the provider, the third holds it
    if n > 2:
        print("opencode/hy4-flash-free")
elif args[0] == "models":
    if mode == "lists":
        print("opencode/direct-free")
    else:
        sys.exit("""REFUSAL""")
'''


@pytest.fixture
def box(tmp_path, monkeypatch):
    d = tmp_path / "bin"
    d.mkdir()
    (d / "fake.py").write_text(FAKE.replace("REFUSAL", REFUSAL), encoding="utf-8")
    if os.name == "nt":
        (d / "opencode.cmd").write_text(f'@"{sys.executable}" "{d / "fake.py"}" %*\r\n')
    else:
        (d / "opencode").write_text(f'#!/bin/sh\nexec "{sys.executable}" "{d / "fake.py"}" "$@"\n')
        (d / "opencode").chmod(0o755)
    monkeypatch.setenv("PATH", str(d) + os.pathsep + os.environ["PATH"])
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "xdg"))
    return d


@pytest.fixture
def cs():
    spec = importlib.util.spec_from_file_location("course_setup_served", ROOT / "lib" / "course_setup.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def port_open(port: int) -> bool:
    with socket.socket() as s:
        s.settimeout(1)
        return s.connect_ex(("127.0.0.1", port)) == 0


def test_a_refused_list_comes_from_a_server_which_is_stopped(cs, box, tmp_path):
    (box / "mode").write_text("refuses")
    log = []
    assert cs.list_models("opencode", tmp_path, lambda *a: log.append(a)) == ["opencode/hy4-flash-free"]
    host, port, password = (box / "serve").read_text().split()
    assert host == "127.0.0.1" and len(password) >= 32
    time.sleep(0.5)
    assert not port_open(int(port)), "the server was left running"
    assert not cs._LIVE
    assert any(REFUSAL in str(a) for a in log), "the log does not say why the server was asked"
    assert password not in str(log) and password not in (box / "calls").read_text()


def test_a_server_that_ends_gives_an_empty_list_soon(cs, box, tmp_path):
    (box / "mode").write_text("dead")
    start = time.monotonic()
    assert cs.list_models("opencode", tmp_path) == []
    assert time.monotonic() - start < 45


def test_a_server_that_never_has_the_provider_is_given_up(cs, box, tmp_path):
    (box / "mode").write_text("refuses")
    code, out = cs.served_models("nobody", tmp_path, seconds=6)
    assert cs.provider_lines(out, "nobody") == []
    assert not port_open(int((box / "serve").read_text().split()[1]))


@pytest.mark.parametrize("mode", ["lists", "old"])
def test_no_server_is_started_when_the_list_came_or_opencode_is_1(cs, box, tmp_path, mode):
    (box / "mode").write_text(mode)
    assert cs.list_models("opencode", tmp_path) == (["opencode/direct-free"] if mode == "lists" else [])
    assert "serve" not in (box / "calls").read_text()


def test_without_any_list_the_preferred_models_are_tried(cs, monkeypatch):
    tried = []

    def sh(cmd, cwd=None, timeout=None):
        tried.append(cmd[cmd.index("-m") + 1])
        return 0, "PONG" if len(tried) == 2 else "Error: busy"

    monkeypatch.setattr(cs, "list_models", lambda *a: [])
    monkeypatch.setattr(cs, "oc_major", lambda: 2)
    monkeypatch.setattr(cs, "sh", sh)
    won, listed = cs.free_model(log=lambda m: None)
    assert won == tried[1] and listed == []
    assert tried == cs.free_model_candidates(cs.DEFAULT_MODEL_PREFERENCE)[:2]


LISTS = [("", "opencode/deepseek-v4.1-flash-free"), ("opencode/abc-free", "opencode/abc-free"),
         ("opencode/glm-5.3-flash-free", "opencode/deepseek-v4.1-flash-free")]   # refused, listed, only a withdrawn one


def pack_with(tmp_path, listed):
    """A pack folder; listed "withdrawn-first" or "no-list": its free-ai.json withdraws the first choice, or is empty."""
    import json
    doc = json.loads((ROOT / "lib" / "free-ai.json").read_text(encoding="utf-8"))
    if listed == "withdrawn-first":
        doc["opencode_free_withdrawn"].append(doc["opencode_free"][0])
    if listed == "no-list":
        doc = {}
    (tmp_path / "lib").mkdir()
    (tmp_path / "lib" / "free-ai.json").write_text(
        "{\n" + ",\n".join(f' "{k}": {json.dumps(v)}' for k, v in doc.items()) + "\n}\n", encoding="utf-8")
    return tmp_path, "" if listed in ("withdrawn-first", "no-list") else listed


LISTS += [("withdrawn-first", "opencode/mimo-v2.6-flash-free"), ("no-list", "")]


@pytest.mark.skipif(os.name == "nt", reason="the Mac and Linux script; its Windows twin is tested below")
@pytest.mark.parametrize("listed,want", LISTS)
def test_the_helper_without_uv_gets_a_course_model_mac(tmp_path, listed, want):
    pack, listed = pack_with(tmp_path, listed)
    src = (ROOT / "setup-mac.sh").read_text(encoding="utf-8")
    func = src[src.index("\nfree_model() {"):]
    func = func[:func.index("\n}\n") + 3]
    script = (f"is_tool() {{ return 1; }}\nsay() {{ :; }}\nopencode() {{ echo '{listed}'; return 1; }}\n"
              f"SCRIPT_DIR='{pack}'\nLOG_FILE=/dev/null\n{func}\nfree_model\n")
    out = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
    assert out.stdout.strip() == want, out.stderr


@pytest.mark.skipif(not shutil.which("powershell.exe") or os.name != "nt", reason="Windows only")
@pytest.mark.parametrize("listed,want", LISTS)
def test_the_helper_without_uv_gets_a_course_model_windows(tmp_path, listed, want):
    pack, listed = pack_with(tmp_path, listed)
    ps = tmp_path / "t.ps1"
    ps.write_text(f"""$ErrorActionPreference = 'Stop'
$src = Get-Content -LiteralPath '{ROOT / "setup-windows.ps1"}' -Raw -Encoding UTF8
$ast = [Management.Automation.Language.Parser]::ParseInput($src, [ref]$null, [ref]$null)
$f = $ast.Find({{ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Free-Model' }}, $true)
function Have($x) {{ $false }}
function Say($x) {{ }}
function Log($x) {{ }}
function opencode {{ '{listed}' }}
$ScriptDir = '{pack}'; $CourseDir = '{ROOT}'
Invoke-Expression $f.Extent.Text
Free-Model
""", encoding="utf-8-sig")
    out = subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(ps)],
                         capture_output=True, text=True, creationflags=0x08000000)
    assert out.stdout.strip() == want, out.stderr
