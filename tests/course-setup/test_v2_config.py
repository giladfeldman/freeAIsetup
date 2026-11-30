"""lib/course_setup.py with OpenCode 2 (2026-11-29): the free model is one that answered, every scripted opencode call
fits the installed version, only OpenRouter's free models can be chosen, OpenCode's own update is switched on in the
student's global settings without losing their settings, and each known failure gets one plain fix.

OpenCode is replaced by a stand-in for lib/course_setup.sh, so nothing here goes online.
  python -m pytest tests/course-setup/test_v2_config.py
MS_TEST_COURSE_SETUP=<path to another course_setup.py> runs the same tests against that file (used to watch every test
fail on the code before this change).
"""
from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import sys

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
CS_PATH = pathlib.Path(os.environ.get("MS_TEST_COURSE_SETUP") or ROOT / "lib" / "course_setup.py")


@pytest.fixture
def cs(tmp_path, monkeypatch):
    """A fresh course_setup with its key, backup-list and global-settings places inside tmp_path."""
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "xdg"))
    spec = importlib.util.spec_from_file_location("course_setup_under_test", CS_PATH)
    mod = importlib.util.module_from_spec(spec)
    # the copy under test reads free-ai.json from its own folder; an old copy saved elsewhere reads the built-in lists
    spec.loader.exec_module(mod)
    mod.KEY_DIR = tmp_path / "keys"
    mod.FALLBACK_FILE = tmp_path / "fallback.json"
    if hasattr(mod, "openrouter_free_models"):
        monkeypatch.setattr(mod, "openrouter_free_models", lambda timeout=60: dict(OR_FREE))
    return mod


LISTED = ["opencode/beam-free", "opencode/deepseek-v4.1-flash-free", "opencode/flint-40b-free",
          "opencode/glm-5.3-flash-free", "opencode/inkling-2-small-free", "opencode/mimo-v2.6-flash-free",
          "opencode/nemotron-3.5-super-vl-free", "opencode/tidepool-alpha-free", "opencode/big-pickle",
          "groq/llama-x", "openrouter-free/google/gemma-4-31b-it:free"]
OR_FREE = {"google/gemma-4-31b-it:free": {"capabilities": {"tools": True, "input": ["text", "image"], "output": ["text"]},
                                          "limit": {"context": 262144, "output": 32768}}}


class FakeOpenCode:
    """Stands in for lib/course_setup.sh: answers like OpenCode 2.4.2 (or 1.19.6) and records every command."""

    def __init__(self, version="opencode v2.4.2", answers=None, listed=LISTED):
        self.version, self.answers, self.listed, self.calls = version, answers or {}, listed, []

    def __call__(self, cmd, cwd=None, timeout=120, stop_on=()):
        self.calls.append(list(cmd))
        if cmd[0] != "opencode":
            return 127, f"{cmd[0]} not found on PATH"
        args = cmd[1:]
        v2 = self.version.startswith("opencode v2")
        if args == ["--version"]:
            return 0, self.version + "\n"
        if not v2 and "--standalone" in args:
            return 1, "Unknown argument: standalone"
        if v2 and "--log-level" in args and args[args.index("--log-level") + 1] not in ("warn", "warning"):
            return 1, 'Invalid value for flag --log-level: "WARN".'
        if args[0] == "models":
            if v2 and len([a for a in args[1:] if not a.startswith("--")]) > 0:
                return 0, "DESCRIPTION\n  List all available models\n"   # v2 prints its help for "models <provider>"
            return 0, "\n".join(self.listed) + "\n"
        if args[0] == "run":
            model = args[args.index("-m") + 1] if "-m" in args else None
            return self.answers.get(model, (1, "\x1b[91mError: \x1b[0mModel unavailable: " + str(model)))
        if args[:2] == ["mcp", "list"]:
            return 0, "No MCP servers configured"
        return 1, "unexpected command"

    def runs(self):
        return [c for c in self.calls if c[1:2] == ["run"]]


PONG = (0, "\x1b[0m\n> build · x\n\x1b[0m\nPONG\n")


# ------------------------------------------------------------------ the free model is one that answered
def test_candidates_order_and_exclusions(cs):
    got = cs.free_model_candidates(LISTED)
    assert got[:3] == ["opencode/deepseek-v4.1-flash-free", "opencode/mimo-v2.6-flash-free",
                       "opencode/nemotron-3.5-super-vl-free"]
    assert len(got) <= 4
    for gone in ("glm-5.3", "tidepool", "inkling", "big-pickle", "groq/"):
        assert not any(gone in m for m in got), gone


def test_free_model_takes_first_that_answers(cs, monkeypatch):
    fake = FakeOpenCode(answers={"opencode/mimo-v2.6-flash-free": PONG})
    monkeypatch.setattr(cs, "sh", fake)
    won, _ = cs.free_model(log=lambda m: None)
    assert won == "opencode/mimo-v2.6-flash-free"
    tried = [c[c.index("-m") + 1] for c in fake.runs()]
    assert tried == ["opencode/deepseek-v4.1-flash-free", "opencode/mimo-v2.6-flash-free"]   # stops at the first answer
    assert all("--standalone" in c for c in fake.runs())


def test_free_model_none_answers_is_bounded(cs, monkeypatch):
    fake = FakeOpenCode(listed=LISTED + [f"opencode/extra{i}-free" for i in range(10)])
    monkeypatch.setattr(cs, "sh", fake)
    won, _ = cs.free_model(log=lambda m: None)
    assert won is None
    assert 1 <= len(fake.runs()) <= 4


def test_an_error_that_quotes_the_question_is_not_an_answer(cs, monkeypatch):
    quoted = (1, 'Error: Model unavailable for "Reply with exactly the word PONG"')
    fake = FakeOpenCode(answers={m: quoted for m in LISTED})
    monkeypatch.setattr(cs, "sh", fake)
    assert cs.free_model(log=lambda m: None)[0] is None


def _main(cs, argv):
    out, err = io.StringIO(), io.StringIO()
    old = sys.argv
    sys.argv = ["course_setup.py", *argv]
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            rc = cs.main()
    finally:
        sys.argv = old
    return rc, out.getvalue(), err.getvalue()


def test_free_model_command(cs, monkeypatch):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/mimo-v2.6-flash-free": PONG}))
    rc, out, _err = _main(cs, ["free-model"])
    assert (rc, out) == (0, "opencode/mimo-v2.6-flash-free\n")
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode())
    rc, out, _err = _main(cs, ["free-model"])
    assert (rc, out) == (1, "")


def test_write_config_uses_the_model_that_answered(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/mimo-v2.6-flash-free": PONG}))
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    assert cfg["model"] == cfg["small_model"] == "opencode/mimo-v2.6-flash-free"


def test_write_config_writes_no_autoupdate(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    assert "autoupdate" not in cfg


def test_openCode_1x_gets_no_keys_it_refuses(cs, monkeypatch, tmp_path):
    """Real OpenCode 1.18.11 (1.19.6 and 2.x accept them) answers "Configuration is invalid ... Unrecognized key(s)" to "policies", "providers"
    (course settings) and "update" (global settings), so a 1.x on this computer gets none of them (review 2026-11-30)."""
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "xdg"))
    monkeypatch.setattr(cs, "KEY_DIR", tmp_path / "keys")
    cs.save_key("openrouter", "sk-or-v1-test-not-a-real-key")
    monkeypatch.setattr(cs, "openrouter_free_models", lambda timeout=60: {"a/b:free": {}})
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version="1.18.11", answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    assert "policies" not in cfg and "providers" not in cfg
    assert cfg["provider"]["openrouter"]["whitelist"] == ["a/b:free"]   # the 1.x money guard stays
    assert not (tmp_path / "xdg" / "opencode" / "opencode.json").exists()
    cs._OC_MAJOR = None


# ------------------------------------------------------------------ every opencode call fits the installed version
def test_commands_for_v2_and_v1(cs, monkeypatch, tmp_path):
    fake = FakeOpenCode()
    monkeypatch.setattr(cs, "sh", fake)
    assert cs.list_models("opencode", tmp_path)[:1] == ["opencode/beam-free"]
    assert cs.oc(["run"], ["-m", "x", "hi"], logs=True) == [
        "opencode", "run", "--print-logs", "--log-level", "warn", "--standalone", "-m", "x", "hi"]
    assert cs.oc(["mcp", "list"]) == ["opencode", "mcp", "list", "--standalone"]
    cs._OC_MAJOR = None
    fake1 = FakeOpenCode(version="1.19.6")
    monkeypatch.setattr(cs, "sh", fake1)
    assert cs.list_models("opencode", tmp_path)[:1] == ["opencode/beam-free"]
    assert ["opencode", "models", "opencode"] in fake1.calls
    assert cs.oc(["run"], ["-m", "x", "hi"], logs=True) == [
        "opencode", "run", "--print-logs", "--log-level", "WARN", "-m", "x", "hi"]


def test_check_step_runs_with_v2_flags(cs, monkeypatch, tmp_path):
    monkeypatch.setattr("time.sleep", lambda s: None)
    fake = FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG})
    monkeypatch.setattr(cs, "sh", fake)
    course = tmp_path / "course"
    (course / "check").mkdir(parents=True)
    with contextlib.redirect_stdout(io.StringIO()):
        cs.check(course, False, tmp_path / "log.txt", ())
    oc_calls = [c for c in fake.calls if c[0] == "opencode" and c[1:] != ["--version"]]
    assert oc_calls and all("--standalone" in c for c in oc_calls), oc_calls
    assert not any("WARN" in c for c in oc_calls)


# ------------------------------------------------------------------ only OpenRouter's free models
def test_money_guard_shape(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cs.save_key("openrouter", "sk-or-v1-test-not-a-real-key")
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    assert {"action": "provider.use", "resource": "openrouter", "effect": "deny"} in cfg["policies"]
    p = cfg["providers"][cs.OPENROUTER_FREE_ID]
    assert p["package"] == "@opencode/ai/providers/openai-compatible"
    assert p["settings"]["baseURL"] == "https://openrouter.ai/api/v1"
    assert p["settings"]["apiKey"].startswith("{file:") and "sk-or" not in json.dumps(cfg)
    assert list(p["models"]) == ["google/gemma-4-31b-it:free"]
    assert cfg["provider"]["openrouter"]["whitelist"] == ["google/gemma-4-31b-it:free"]   # OpenCode 1.x's guard


def test_money_guard_without_key_still_switches_openrouter_off(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    assert {"action": "provider.use", "resource": "openrouter", "effect": "deny"} in cfg["policies"]
    assert "providers" not in cfg


def test_free_entries_check_name_price_and_tools(cs):
    def m(mid, prompt="0", completion="0", tools=True, **extra):
        return {"id": mid, "pricing": {"prompt": prompt, "completion": completion, **extra}, "context_length": 1000,
                "top_provider": {"max_completion_tokens": 100}, "architecture": {"input_modalities": ["text", "audio"]},
                "supported_parameters": ["tools"] if tools else []}
    got = cs.openrouter_free_entries([m("a/free-one:free"), m("b/paid"), m("c/priced:free", prompt="0.000001"),
                                      m("d/no-tools:free", tools=False), m("e/request-fee:free", request="0.01"),
                                      m("f/bad-price:free", prompt="n/a")])
    assert list(got) == ["a/free-one:free"]
    assert got["a/free-one:free"] == {"capabilities": {"tools": True, "input": ["text"], "output": ["text"]},
                                      "limit": {"context": 1000, "output": 100}}


def test_free_list_falls_back_to_previous_settings(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "openrouter_free_models", lambda timeout=60: {})
    monkeypatch.setattr(cs, "sh", FakeOpenCode(listed=[]))
    course = tmp_path / "course"
    course.mkdir()
    (course / "opencode.json").write_text(json.dumps({"providers": {"openrouter-free": {"models": dict(OR_FREE)}}}))
    assert cs.openrouter_free_list(course, "{file:x}", log=lambda m: None) == OR_FREE


def test_key_test_writes_backup_with_the_free_provider(cs, monkeypatch, tmp_path):
    fake = FakeOpenCode(answers={"openrouter-free/google/gemma-4-31b-it:free": PONG})
    monkeypatch.setattr(cs, "sh", fake)
    cs.save_key("openrouter", "sk-or-v1-test-not-a-real-key")
    with contextlib.redirect_stdout(io.StringIO()):
        cs.test_keys(tmp_path, cs.Table(), lambda *a: None)
    backups = json.loads(cs.FALLBACK_FILE.read_text(encoding="utf-8"))
    assert [(b["providerID"], b["modelID"]) for b in backups] == [("openrouter-free", "google/gemma-4-31b-it:free")]


def test_pick_keeps_only_free_models_of_the_free_provider(cs):
    assert cs.pick(["openrouter-free/x/paid", "openrouter-free/x/m:free"], [":free"]) == "openrouter-free/x/m:free"
    assert cs.pick(["openrouter-free/x/paid-free"], ["free"]) is None


# ------------------------------------------------------------------ OpenCode's own update, global settings
def test_global_update_keeps_the_students_settings(cs, monkeypatch, tmp_path):
    g = tmp_path / "xdg" / "opencode" / "opencode.json"
    g.parent.mkdir(parents=True)
    g.write_text(json.dumps({"theme": "tokyonight", "update": "notify", "provider": {"x": {"options": {}}}}))
    assert cs.set_global_update(log=lambda m: None) is True
    doc = json.loads(g.read_text(encoding="utf-8"))
    assert doc == {"theme": "tokyonight", "update": "auto", "provider": {"x": {"options": {}}}}


def test_global_update_creates_the_file(cs, tmp_path):
    assert cs.set_global_update(log=lambda m: None) is True
    assert json.loads((tmp_path / "xdg" / "opencode" / "opencode.json").read_text(encoding="utf-8")) == {"update": "auto"}


def test_global_update_never_overwrites_a_file_with_comments(cs, tmp_path):
    g = tmp_path / "xdg" / "opencode" / "opencode.json"
    g.parent.mkdir(parents=True)
    text = '// my settings\n{"theme": "tokyonight",}\n'
    g.write_text(text)
    notes = []
    assert cs.set_global_update(log=notes.append) is False
    assert g.read_text() == text
    assert notes and "not plain JSON" in notes[0]


def test_write_config_switches_on_the_global_update(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cs.write_config(tmp_path / "course", log=lambda m: None)
    g = tmp_path / "xdg" / "opencode" / "opencode.json"
    assert json.loads(g.read_text(encoding="utf-8"))["update"] == "auto"


# ------------------------------------------------------------------ one plain fix per known failure
UPD = "install-windows.cmd -Update" if os.name == "nt" else "bash setup-mac.sh --update"


@pytest.mark.parametrize("said, limited, want", [
    ("Error: OpenCode 1.19.6 no longer supports free models", False, "OpenCode is too old for the free models"),
    ("OpenCode 2.0.0 or newer is required", False, "OpenCode is too old for the free models"),
    ("Update to the latest version to keep using free models", False, "OpenCode is too old for the free models"),
    ("\x1b[91mError: \x1b[0mModel unavailable: opencode/glm-5.3-flash-free", False, "this free model was withdrawn"),
    ("Error: Upstream request failed: Model is unavailable.", False, "this free model was withdrawn"),
    ("ProviderModelNotFoundError: model not found", False, "this free model was withdrawn"),
    ("Error: No model is available for session ses_1", False, "start a new chat"),
    ("Free usage limit reached. Connect a provider", True, "Add a free key"),
    ("Error: this model is not available in your region", False, "refuse this network or region"),
    # OpenCode 2.4.2 wording (in its binary): a region refusal that also says "Model unavailable"
    ("Error: Model unavailable: opencode/x-free is not available in this session's location", False,
     "refuse this network or region"),
    ("HTTP 429 Too Many Requests", False, "busy or rate-limited"),
])
def test_each_failure_has_its_fix(cs, said, limited, want):
    got = cs.ai_hint(said, limited)
    assert want in got
    if "too old" in want or "withdrawn" in want:
        assert UPD in got
