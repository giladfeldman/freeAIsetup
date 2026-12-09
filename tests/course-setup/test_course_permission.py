"""The course folder's OpenCode settings block deleting files and admin commands, as the AI helper's do (d-e68c47).

Free models ran shell commands in 12 of 20 edit runs of the PolyU Hackathon 2 test (2026-12-03), despite instructions.
Commands still run without asking (an "ask" prompt froze the keyboard in class, 2026-11-09), but deleting files, admin
rights and permission changes are refused. The rules are the helper's own, read from both setup scripts here, so the
three copies cannot drift apart; tests/opencode-canary.py checks with real OpenCode that such a rule refuses "rm".
"""
import json
import pathlib
import re

import pytest

from test_v2_config import PONG, ROOT, FakeOpenCode, cs  # noqa: F401  (cs is a fixture)


def helper_bash_rules(script: str) -> dict:
    text = (ROOT / script).read_text(encoding="utf-8")
    m = re.search(r'"bash": (\{[^{}]*\})', text)
    assert m, f"no bash rules in {script}"
    return json.loads(m.group(1))


@pytest.mark.parametrize("version", ["opencode v2.4.2", "opencode v1.19.6", "opencode v1.18.11"])
def test_course_settings_refuse_deleting_and_admin_commands(cs, monkeypatch, tmp_path, version):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version=version, answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    bash = cfg.get("permission", {}).get("bash")
    assert bash == helper_bash_rules("setup-windows.ps1") == helper_bash_rules("setup-mac.sh")
    assert bash["*"] == "allow"   # other commands still run without a prompt
    for cmd in ("rm *", "*rm -rf*", "sudo *", "Remove-Item*", "del *", "chmod *"):
        assert bash[cmd] == "deny", cmd
    assert set(cfg["permission"]) == {"bash"}   # file edits keep OpenCode's own default (undo works for them)


def test_the_course_instructions_say_deleting_is_left_to_the_student():
    text = (ROOT / "course-kit" / "AGENTS.md").read_text(encoding="utf-8")
    assert re.search(r"delet\w+ files?.{0,120}(blocked|refused|not allowed)", text, re.I | re.S), \
        "course-kit/AGENTS.md does not tell the model that deleting files is blocked"
