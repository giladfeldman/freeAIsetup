"""The setup scripts' own free-model pick, used when the course helper cannot run (no uv): it must skip the
withdrawn models and the EU-unavailable ones of lib/free-ai.json, each by its whole name (d-11df3c).

Each script's function is cut out of the script and run with stand-ins for uv (missing) and OpenCode (a fixed model
list), so the test runs the real lines.
"""
import json
import os
import pathlib
import shutil
import subprocess

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
# the order OpenCode lists them: a withdrawn one, an EU-unavailable one, one that differs from an EU entry only where
# that entry has a dot (a dot is not "any character"), then the one to pick
LISTED = ["opencode/tidepool-alpha-free", "opencode/inkling-2-small-free", "opencode/v4x1-free",
          "opencode/deepseek-v4.1-flash-free"]
DOC = {"opencode_free_withdrawn": ["tidepool-alpha-free"],
       "opencode_free_eu_unavailable": ["inkling-2-small-free", "v4.1-free"]}
WANT = "opencode/v4x1-free"
# on Windows, Git's bash (the bash on the PATH there can be WSL's, which cannot see these files)
BASH = "C:/Program Files/Git/bin/bash.exe" if os.name == "nt" else shutil.which("bash")


def cut(text: str, start: str) -> str:
    lines = text.splitlines()
    i = next(n for n, ln in enumerate(lines) if ln.startswith(start))
    j = next(n for n in range(i + 1, len(lines)) if lines[n] == "}")
    return "\n".join(lines[i:j + 1])


@pytest.fixture
def pack(tmp_path):
    (tmp_path / "lib").mkdir()
    # written as the real file is: one line per field
    body = ",\n".join(f' "{k}": {json.dumps(v)}' for k, v in DOC.items())
    (tmp_path / "lib" / "free-ai.json").write_text("{\n" + body + "\n}\n", encoding="utf-8")
    return tmp_path


@pytest.mark.skipif(not BASH or not pathlib.Path(BASH).is_file(), reason="no bash")
def test_mac_fallback_skips_withdrawn_and_eu_models_by_whole_name(pack):
    fn = cut((ROOT / "setup-mac.sh").read_text(encoding="utf-8"), "free_model()")
    script = "\n".join([
        "have() { return 1; }", "say() { :; }",
        "opencode() { printf '%s\\n' " + " ".join(LISTED) + "; }",
        f"SCRIPT_DIR='{pack.as_posix()}'; LOG_FILE=/dev/null",
        fn, "free_model"])
    out = subprocess.run([BASH, "-c", script], capture_output=True, text=True, timeout=60)
    assert out.stdout.strip() == WANT, (out.stdout, out.stderr)


@pytest.mark.skipif(not shutil.which("powershell"), reason="no Windows PowerShell")
def test_windows_fallback_skips_withdrawn_and_eu_models_by_whole_name(pack):
    fn = cut((ROOT / "setup-windows.ps1").read_text(encoding="utf-8"), "function Free-Model")
    listed = ",".join(f"'{m}'" for m in LISTED)
    script = "\n".join([
        "function Have { $false }", "function Say { }", "function Log { }",
        f"function opencode {{ {listed} }}",
        f"$ScriptDir = '{pack}'; $CourseDir = '{pack}'",
        fn, "Free-Model"])
    out = subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-Command", script],
                         capture_output=True, text=True, timeout=120, creationflags=0x08000000)
    assert out.stdout.strip() == WANT, (out.stdout, out.stderr)
