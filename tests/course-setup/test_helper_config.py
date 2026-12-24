"""The AI helper folder's opencode.json (setup-windows.ps1 Start-Doctor, setup-mac.sh doctor): the lines that write it
are run as they are in each script, with OpenCode's version stubbed, and the result is read as JSON:
  - OpenCode 1.19 and newer: OpenCode's own OpenRouter, Groq, Google and NVIDIA providers are switched off (the
    course's money guard, lib/course_setup.GUARDED_PROVIDERS) and GitHub Copilot too (d-464503);
  - OpenCode before 1.19 (refuses both settings): neither is written, and the file is still valid JSON.
With a real OpenCode 1.19 or newer (MS_TEST_OPENCODE, tmp/**/opencode[.exe]) and a fake GITHUB_TOKEN, OpenCode's
server (/config/providers) offers no github-copilot and shows no token with the helper settings; on OpenCode 1.x the same
settings without the switch-off do show both (control; OpenCode 2.4 offers no Copilot either way).
  python -m pytest tests/course-setup/test_helper_config.py -s
"""
from __future__ import annotations

import json
import os
import pathlib
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "lib"))
import course_setup as cs  # noqa: E402

ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")


def win_lines() -> str:
    s = (ROOT / "setup-windows.ps1").read_text(encoding="utf-8")
    start = s.index("  $ocv = OpenCode-ExeVersion 'opencode'")
    end = s.index("  [IO.File]::WriteAllText((Join-Path $help 'opencode.json')", start)
    return s[start:end]


def mac_lines() -> str:
    s = (ROOT / "setup-mac.sh").read_text(encoding="utf-8")
    start = s.index("  local ocv p guard=")
    end = s.index('> "$help/opencode.json"', start) + len('> "$help/opencode.json"')
    return s[start:end]


def helper_cfg_windows(version: str) -> dict:
    ps = shutil.which("powershell") or shutil.which("pwsh")
    if not ps:
        pytest.skip("no PowerShell")
    script = ("function OpenCode-ExeVersion { param($x) return $env:FAKE_V }\n$model = 'opencode/x-free'\n"
              + win_lines() + "\n[Console]::Out.Write($cfg)\n")
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as d:
        f = pathlib.Path(d) / "h.ps1"
        f.write_text(script, encoding="utf-8-sig")
        out = subprocess.run([ps, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(f)], capture_output=True,
                             text=True, encoding="utf-8", env={**os.environ, "FAKE_V": version}, timeout=60)
    assert out.returncode == 0, out.stderr
    return json.loads(out.stdout)


def helper_cfg_mac(version: str) -> dict:
    # Git for Windows' bash, never Windows' own System32 bash.exe (the WSL launcher), which PATH may find first
    git_bash = pathlib.Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "Git" / "bin" / "bash.exe"
    bash = str(git_bash) if os.name == "nt" and git_bash.is_file() else shutil.which("bash")
    if not bash or (os.name == "nt" and pathlib.Path(bash).parent.name.lower() == "system32"):
        pytest.skip("no bash")
    s = (ROOT / "setup-mac.sh").read_text(encoding="utf-8")
    oc_version = re.search(r"^oc_version\(\) \{.*?^\}", s, re.M | re.S).group(0)
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as d:
        script = (oc_version + "\nopencode() { echo \"$FAKE_V\"; }\nmodel=opencode/x-free\nhelp=\"$1\"\n"
                  "w() {\n" + mac_lines() + "\n}\nw\ncat \"$help/opencode.json\"\n")
        f = pathlib.Path(d) / "h.sh"
        f.write_text(script, encoding="utf-8", newline="\n")
        out = subprocess.run([bash, str(f).replace("\\", "/"), d.replace("\\", "/")], capture_output=True, text=True,
                             encoding="utf-8", env={**os.environ, "FAKE_V": version}, timeout=60)
    assert out.returncode == 0, out.stderr
    return json.loads(out.stdout)


WRITERS = {"windows": helper_cfg_windows, "mac": helper_cfg_mac}
VERSIONS = {"windows": ("2.4.2", "1.19.6", "1.18.11"), "mac": ("opencode v2.4.2", "1.19.6", "1.18.11")}


@pytest.mark.parametrize("system", list(WRITERS))
def test_helper_switches_off_paid_providers_and_copilot(system):
    new, mid, old = VERSIONS[system]
    for v in (new, mid):
        cfg = WRITERS[system](v)
        denied = {p["resource"] for p in cfg["policies"] if p["action"] == "provider.use" and p["effect"] == "deny"}
        assert denied == set(cs.GUARDED_PROVIDERS), (v, denied)
        assert cfg["disabled_providers"] == ["github-copilot", *cs.GUARDED_PROVIDERS], v
        # only OpenCode's own free models: any other provider (Anthropic, OpenAI, ...) from a student's own key stays
        # out of the helper as of the course folder (d-5ac597)
        assert cfg["enabled_providers"] == ["opencode"], v
        assert cfg["model"] == "opencode/x-free" and cfg["permission"]["bash"]["rm *"] == "deny"
    cfg = WRITERS[system](old)
    assert "policies" not in cfg and "disabled_providers" not in cfg and "enabled_providers" not in cfg
    assert cfg["model"] == "opencode/x-free"


def binaries() -> list[pathlib.Path]:
    found = [pathlib.Path(os.environ["MS_TEST_OPENCODE"])] if os.environ.get("MS_TEST_OPENCODE") else []
    tmp = ROOT / "tmp" if (ROOT / "tmp").is_dir() else ROOT.parents[2] / "tmp"   # a worktree uses the main folder's
    if tmp.is_dir():
        found += sorted(tmp.glob("**/opencode.exe" if os.name == "nt" else "**/opencode"))
    seen, out = set(), []
    for b in found:
        try:
            v = subprocess.run([str(b), "--version"], capture_output=True, text=True, timeout=60).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            continue
        if v and v not in seen:
            seen.add(v)
            out.append(b)
    return out


def server_providers(binary: pathlib.Path, folder: pathlib.Path, env: dict) -> str:
    """What OpenCode's own server says at /config/providers (where the Codespace's token showed, d-8bf626)."""
    with socket.socket() as so:
        so.bind(("127.0.0.1", 0))
        port = so.getsockname()[1]
    # OpenCode takes its project folder from $PWD, not the working folder (lib/course_setup.sh does the same)
    p = subprocess.Popen([str(binary), "serve", "--port", str(port), "--hostname", "127.0.0.1"], cwd=folder,
                         env={**env, "PWD": str(folder.resolve())}, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL,
                         creationflags=0x08000000 if os.name == "nt" else 0)
    try:
        for _ in range(90):
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{port}/config/providers", timeout=60) as r:
                    return r.read().decode("utf-8", "replace")
            except OSError:
                time.sleep(1)
        return ""
    finally:
        if os.name == "nt":
            subprocess.run(["taskkill", "/T", "/F", "/PID", str(p.pid)], capture_output=True)
        else:
            p.kill()


@pytest.mark.parametrize("binary", binaries() or [None])
def test_real_opencode_hides_copilot_in_the_helper_folder(binary, tmp_path):
    if binary is None:
        pytest.skip("no OpenCode binary")
    v = subprocess.run([str(binary), "--version"], capture_output=True, text=True, timeout=60).stdout.strip()
    m = re.search(r"(\d+)\.(\d+)", v)
    if not m or (int(m.group(1)), int(m.group(2))) < (1, 19):
        pytest.skip(f"OpenCode {v} gets neither setting")
    cfg = helper_cfg_windows("2.4.2") if os.name == "nt" else helper_cfg_mac("opencode v2.4.2")
    env = {k: val for k, val in os.environ.items() if not k.endswith("_API_KEY") and "PROXY" not in k.upper()}
    env.update(HOME=str(tmp_path), USERPROFILE=str(tmp_path), XDG_CONFIG_HOME=str(tmp_path / ".config"),
               XDG_DATA_HOME=str(tmp_path / ".local/share"), XDG_CACHE_HOME=str(tmp_path / ".cache"),
               XDG_STATE_HOME=str(tmp_path / ".local/state"), OPENCODE_DISABLE_AUTOUPDATE="1",
               # every name Copilot may read: models.dev now names COPILOT_GITHUB_TOKEN, not GITHUB_TOKEN (seen
               # 2026-12-08); with GITHUB_TOKEN alone the 1.x control showed no Copilot whenever OpenCode loaded the
               # live catalogue, and the test proved nothing
               GITHUB_TOKEN="ghp_test_not_a_real_token", COPILOT_GITHUB_TOKEN="ghp_test_not_a_real_token",
               GH_TOKEN="ghp_test_not_a_real_token")
    said = {}
    # the control has neither switch-off: the block list (disabled_providers) nor the allow list (enabled_providers,
    # d-5ac597), either of which hides Copilot
    control = {k: val for k, val in cfg.items() if k not in ("disabled_providers", "enabled_providers")}
    for name, c in (("control", control), ("helper", cfg)):
        d = tmp_path / name
        d.mkdir()
        (d / "opencode.json").write_text(json.dumps(c), encoding="utf-8")
        said[name] = server_providers(binary, d, env)
    # under load OpenCode 1.19.6 sometimes cannot read its model catalogue and then offers no Copilot at all: the
    # control gets up to three tries before it counts as "proves nothing" (d-e72c0b: 1 of 1 in a full queue run,
    # 18 of 18 alone)
    for _retry in range(2):
        if m.group(1) != "1" or ("github-copilot" in said["control"] and "ghp_test" in said["control"]):
            break
        said["control"] = server_providers(binary, tmp_path / "control", env)
    shown = {k: ("github-copilot" in t, "ghp_test" in t) for k, t in said.items()}
    print(f"\n  OpenCode {v}: (Copilot offered, token shown) without the switch-off {shown['control']}, "
          f"helper folder {shown['helper']}")
    assert said["helper"], "the server never answered with the helper settings (refused?)"
    assert shown["helper"] == (False, False)
    if m.group(1) == "1":   # 1.x offers Copilot from GITHUB_TOKEN (d-8bf626): the control must show it
        assert shown["control"] == (True, True), "control: no Copilot with GITHUB_TOKEN (the test would prove nothing)"
