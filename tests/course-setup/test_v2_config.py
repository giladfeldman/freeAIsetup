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
import shutil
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
    assert len([m for m in got if m not in cs.OWN_LIMIT_FREE]) <= 4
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
    assert set(cfg.get("providers", {})) <= {cs.KILO_ID}   # no OpenRouter provider without a key; Kilo needs none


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


@pytest.mark.parametrize("source", ["catalogue", "old-entry-without-limits", "old-whitelist"])
def test_every_free_list_fallback_gives_models_tools(cs, monkeypatch, tmp_path, source):
    """d-1716fb: an entry without "tools" left OpenCode without its file tools. Every fallback source carries them."""
    monkeypatch.setattr(cs, "openrouter_free_models", lambda timeout=60: {})
    listed = ["openrouter/a/one:free", "openrouter/b/paid"] if source == "catalogue" else []
    monkeypatch.setattr(cs, "sh", FakeOpenCode(listed=listed))
    course = tmp_path / "course"
    course.mkdir()
    old = {"old-entry-without-limits": {"providers": {"openrouter-free": {"models": {"a/one:free": {}}}}},
           "old-whitelist": {"provider": {"openrouter": {"whitelist": ["a/one:free", "b/paid"]}}}}.get(source, {})
    (course / "opencode.json").write_text(json.dumps(old))
    got = cs.openrouter_free_list(course, "{file:x}", log=lambda m: None)
    assert got == {"a/one:free": cs.free_entry()}
    assert got["a/one:free"]["capabilities"]["tools"] is True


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
    # an older chat whose model is gone, continued on OpenCode 2.4.4 (local probe 2026-12-03, d-6104fc); a 1.x chat
    # itself continued on 2.4.4 and answered. The same words as a withdrawn model, so that fix names both.
    ("Error: Model unavailable: backup/backup-free", False, "start a new chat"),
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


# ------------------------------------------------------------------ no model pinned that did not answer (d-5392e7)
def test_no_answer_keeps_the_previous_answered_model(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "sh", FakeOpenCode())   # nothing answers
    course = tmp_path / "course"
    course.mkdir()
    (course / "opencode.json").write_text(json.dumps({"model": "opencode/mimo-v2.6-flash-free"}))
    cfg = json.loads(cs.write_config(course, log=lambda m: None).read_text(encoding="utf-8"))
    assert cfg["model"] == cfg["small_model"] == "opencode/mimo-v2.6-flash-free"


@pytest.mark.parametrize("previous, listed", [
    (None, LISTED),                                       # first run, nothing answered
    (None, []),                                           # listing empty too
    ("opencode/glm-5.3-flash-free", LISTED),              # the previous model was withdrawn since
    ("opencode/gone-free", LISTED),                       # no longer listed
    ("opencode/big-pickle", LISTED),                      # not a free model
    ("groq/llama-x", LISTED),                             # not an OpenCode free model
])
def test_no_answer_and_no_usable_previous_model_sets_none(cs, monkeypatch, tmp_path, previous, listed):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(listed=listed))
    course = tmp_path / "course"
    course.mkdir()
    if previous:
        (course / "opencode.json").write_text(json.dumps({"model": previous}))
    notes = []
    cfg = json.loads(cs.write_config(course, log=notes.append).read_text(encoding="utf-8"))
    assert "model" not in cfg and "small_model" not in cfg, cfg.get("model")
    assert any("no model is set" in n for n in notes)


def test_check_without_a_set_model_tries_the_listed_free_models(cs, monkeypatch, tmp_path):
    monkeypatch.setattr("time.sleep", lambda s: None)
    fake = FakeOpenCode(answers={})
    monkeypatch.setattr(cs, "sh", fake)
    course = tmp_path / "course"
    (course / "check").mkdir(parents=True)
    (course / "opencode.json").write_text(json.dumps({"$schema": "https://opencode.ai/config.json"}))
    with contextlib.redirect_stdout(io.StringIO()):
        cs.check(course, False, tmp_path / "log.txt", ())
    tried = [c[c.index("-m") + 1] for c in fake.runs() if "-m" in c]
    assert tried[:2] == ["opencode/deepseek-v4.1-flash-free", "opencode/mimo-v2.6-flash-free"]


# ------------------------------------------------------------------ the server's floor above ours (d-2c4402)
# OpenCode's server refuses an OpenCode it calls too old (1.x on 2026-11-29: "no longer supports free models ...
# update to the latest version"). If it raises that floor above the version the setup installs, the course update
# sees nothing to do; the check then runs OpenCode's own upgrade once and tries again.
SAID_TOO_OLD = (1, "Error: This version of OpenCode no longer supports free models. Please update to the latest version.")


class TooOldOpenCode(FakeOpenCode):
    def __init__(self, version, upgrade_works, extract):
        super().__init__(version=version)
        self.upgrade_works, self.extract = upgrade_works, extract

    def __call__(self, cmd, cwd=None, timeout=120, stop_on=()):
        if cmd[:2] == ["opencode", "upgrade"]:
            self.calls.append(list(cmd))
            if not self.upgrade_works:
                return 1, "Error: could not detect the installation method"
            self.version = "opencode v2.9.0"
            return 0, "Upgrade complete"
        if cmd[0] == "opencode" and cmd[1:2] == ["run"]:
            self.calls.append(list(cmd))
            if self.version == "opencode v2.9.0":
                self.extract.write_text("field,value\nsample_size,412\n", encoding="utf-8")
                return 0, "done"
            return SAID_TOO_OLD
        return super().__call__(cmd, cwd, timeout, stop_on)


def _check_too_old(cs, monkeypatch, tmp_path, version, upgrade_works):
    monkeypatch.setattr("time.sleep", lambda s: None)
    cs._OC_MAJOR = None
    course = tmp_path / "course"
    (course / "check").mkdir(parents=True)
    fake = TooOldOpenCode(version, upgrade_works, course / "check" / "out" / "extract.csv")
    monkeypatch.setattr(cs, "sh", fake)
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        cs.check(course, False, tmp_path / "log.txt", ())
    cs._OC_MAJOR = None
    ai = [line for line in out.getvalue().splitlines() if "AI step" in line]
    return fake, " ".join(ai)


@pytest.mark.parametrize("version,flag", [("opencode v2.4.2", []), ("1.19.6", ["--major"])])
def test_too_old_for_the_server_upgrades_once_and_tries_again(cs, monkeypatch, tmp_path, version, flag):
    fake, row = _check_too_old(cs, monkeypatch, tmp_path, version, True)
    upgrades = [c for c in fake.calls if c[:2] == ["opencode", "upgrade"]]
    assert upgrades == [["opencode", "upgrade", *flag]]
    assert "OK" in row and "upgraded: now opencode v2.9.0" in row, row
    # the try after the upgrade is a v2 call (the version was asked again)
    assert "--standalone" in fake.runs()[-1]


def test_too_old_and_the_upgrade_fails_says_so_once(cs, monkeypatch, tmp_path):
    fake, row = _check_too_old(cs, monkeypatch, tmp_path, "opencode v2.4.2", False)
    assert len([c for c in fake.calls if c[:2] == ["opencode", "upgrade"]]) == 1
    assert "FAIL" in row and "upgrade did not work" in row and "could not detect the installation method" in row, row


def test_other_failures_do_not_upgrade(cs, monkeypatch, tmp_path):
    monkeypatch.setattr("time.sleep", lambda s: None)
    course = tmp_path / "course"
    (course / "check").mkdir(parents=True)
    fake = FakeOpenCode(answers={})
    monkeypatch.setattr(cs, "sh", fake)
    with contextlib.redirect_stdout(io.StringIO()):
        cs.check(course, False, tmp_path / "log.txt", ())
    assert not [c for c in fake.calls if c[:2] == ["opencode", "upgrade"]]


# ------------------------------------------------------------------ OpenCode before 1.19 and "update" (d-62f48e)
def test_old_opencode_gets_an_earlier_update_setting_removed(cs, monkeypatch, tmp_path):
    g = tmp_path / "xdg" / "opencode" / "opencode.json"
    g.parent.mkdir(parents=True)
    g.write_text(json.dumps({"theme": "tokyonight", "update": "auto"}))
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version="1.18.11", answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cs.write_config(tmp_path / "course", log=lambda m: None)
    assert json.loads(g.read_text(encoding="utf-8")) == {"theme": "tokyonight"}
    cs._OC_MAJOR = None


def _check_v118(cs, monkeypatch, tmp_path) -> str:
    monkeypatch.setattr("time.sleep", lambda s: None)
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version="1.18.11"))
    monkeypatch.setattr(cs, "exe", lambda n: "/x/" + n)
    course = tmp_path / "course"
    (course / "check").mkdir(parents=True)
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        cs.check(course, True, tmp_path / "log.txt", ())
    cs._OC_MAJOR = None
    return out.getvalue()


def test_old_opencode_check_repairs_the_global_settings(cs, monkeypatch, tmp_path):
    g = tmp_path / "xdg" / "opencode" / "opencode.json"
    g.parent.mkdir(parents=True)
    g.write_text(json.dumps({"update": "auto"}))
    _check_v118(cs, monkeypatch, tmp_path)
    assert json.loads(g.read_text(encoding="utf-8")) == {}


def test_old_opencode_global_file_with_comments_is_reported(cs, monkeypatch, tmp_path):
    g = tmp_path / "xdg" / "opencode" / "opencode.json"
    g.parent.mkdir(parents=True)
    text = '// mine\n{"update": "auto",}\n'
    g.write_text(text)
    assert "WARN  OpenCode settings" in _check_v118(cs, monkeypatch, tmp_path)
    assert g.read_text() == text


def test_new_opencode_keeps_the_update_setting(cs, monkeypatch, tmp_path):
    g = tmp_path / "xdg" / "opencode" / "opencode.json"
    g.parent.mkdir(parents=True)
    g.write_text(json.dumps({"update": "auto"}))
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cs.write_config(tmp_path / "course", log=lambda m: None)
    assert json.loads(g.read_text(encoding="utf-8")) == {"update": "auto"}


# ------------------------------------------------------------------ no GitHub Copilot from a GITHUB_TOKEN (d-8bf626)
# OpenCode 1.19.6 with GITHUB_TOKEN set (every Codespace) offered a "github-copilot" provider using that token; a
# policies deny did not remove it, "disabled_providers" did (local probe 2026-12-03). 2.4.4 accepts the key too.
@pytest.mark.parametrize("version,want", [("opencode v2.4.4", True), ("1.19.6", True), ("1.18.11", False)])
def test_copilot_is_switched_off_where_the_setting_is_read(cs, monkeypatch, tmp_path, version, want):
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version=version, answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cs.write_config(tmp_path / "course", log=lambda m: None)
    cfg = json.loads((tmp_path / "course" / "opencode.json").read_text(encoding="utf-8"))
    cs._OC_MAJOR = None
    assert ("github-copilot" in cfg.get("disabled_providers", [])) is want


# ------------------------------------------------------------------ key check: refused network vs bad key (d-b247bc)
# What OpenCode 2.4.4 printed for a key check against a fake service (local probe 2026-12-03): a 403 with a JSON error
# "Forbidden" (as Groq answered Hong Kong), a 403 with a plain "Access denied" (as Groq answered a Singapore VPN), a
# 401 (wrong key), and a proxy where nothing answers.
SAID_403_JSON = "> build · openai/gpt-oss-120b\nError: Forbidden"
SAID_403_TEXT = "> build · openai/gpt-oss-120b\nError: Provider request failed with HTTP 403: Access denied"
SAID_401 = "> build · openai/gpt-oss-120b\nError: Invalid API Key"
SAID_DEAD_PROXY = ("! retrying (attempt 11): ECONNREFUSED: Unable to connect. Is the computer able to access the url?\n"
                   "Error: ECONNREFUSED: Unable to connect. Is the computer able to access the url?")
KEY_MODELS = {"openrouter": "openrouter-free/google/gemma-4-31b-it:free", "groq": "groq-free/openai/gpt-oss-120b",
              "google": "google-free/gemini-3.5-flash-lite", "nvidia": "nvidia-free/z-ai/glm-5.3-flash",
              "requesty": "requesty-free/nvidia/nemotron-3-ultra-550b-a55b", "zai": "zai-free/glm-4.7-flash",
              "cloudflare-workers-ai": "cloudflare-workers-ai-free/@cf/zai-org/glm-4.7-flash",
              "blablador": "blablador-free/alias-code"}
PROXY_VARS = ("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy")


def _key_row(cs, monkeypatch, tmp_path, pid, said):
    fake = FakeOpenCode(listed=list(KEY_MODELS.values()), answers={KEY_MODELS[pid]: (1, said)})
    monkeypatch.setattr(cs, "sh", fake)
    save_test_key(cs, pid)
    t = cs.Table()
    with contextlib.redirect_stdout(io.StringIO()):
        cs.test_keys(tmp_path, t, lambda *a: None)
    rows = [r for r in t.rows if r[1].startswith("Key:")]
    assert len(rows) == 1 and rows[0][0] == "WARN", rows
    return rows[0][2]


@pytest.fixture
def no_proxy(monkeypatch):
    for v in PROXY_VARS:
        monkeypatch.delenv(v, raising=False)


@pytest.mark.parametrize("pid", list(KEY_MODELS))
@pytest.mark.parametrize("said", [SAID_403_JSON, SAID_403_TEXT])
def test_key_refused_by_region_says_so_and_offers_the_others(cs, monkeypatch, tmp_path, no_proxy, pid, said):
    why = _key_row(cs, monkeypatch, tmp_path, pid, said)
    name = dict((p, n) for p, n, _u, _h in cs.PROVIDERS)[pid]
    assert f"{name} is not available in your region" in why
    assert "key was not accepted" not in why and "busy" not in why
    assert all(n in why for p, n, _u, _h in cs.PROVIDERS if p != pid)


@pytest.mark.parametrize("pid", list(KEY_MODELS))
def test_key_wrong_is_still_a_wrong_key(cs, monkeypatch, tmp_path, no_proxy, pid):
    assert "the key was not accepted" in _key_row(cs, monkeypatch, tmp_path, pid, SAID_401)


def test_a_number_403_inside_other_text_is_not_a_refusal(cs, monkeypatch, tmp_path, no_proxy):
    assert "region" not in _key_row(cs, monkeypatch, tmp_path, "groq", "Error: request req_14030 failed, try later")


# ------------------------------------------------------------------ a dead proxy is named, not "busy" (d-7ef3ce)
def _closed_port():
    import socket
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


@pytest.mark.parametrize("pid", list(KEY_MODELS))
def test_key_through_a_dead_proxy_names_the_proxy(cs, monkeypatch, tmp_path, no_proxy, pid):
    port = _closed_port()
    monkeypatch.setenv("HTTPS_PROXY", f"http://127.0.0.1:{port}")
    why = _key_row(cs, monkeypatch, tmp_path, pid, SAID_DEAD_PROXY)
    assert "HTTPS_PROXY" in why and f"127.0.0.1:{port}" in why and "busy" not in why


def test_key_unreachable_without_a_proxy_does_not_blame_the_service(cs, monkeypatch, tmp_path, no_proxy):
    why = _key_row(cs, monkeypatch, tmp_path, "groq", SAID_DEAD_PROXY)
    assert "could not be reached" in why and "busy" not in why and "PROXY" not in why


def test_key_busy_with_a_dead_proxy_does_not_blame_the_proxy(cs, monkeypatch, tmp_path, no_proxy):
    monkeypatch.setenv("HTTPS_PROXY", f"http://127.0.0.1:{_closed_port()}")
    why = _key_row(cs, monkeypatch, tmp_path, "groq", "Error: Rate limit reached for model")
    assert "busy" in why and "PROXY" not in why


def test_no_answer_note_names_a_dead_proxy(cs, monkeypatch, tmp_path, no_proxy):
    port = _closed_port()
    monkeypatch.setenv("HTTPS_PROXY", f"http://127.0.0.1:{port}")
    monkeypatch.setattr(cs, "sh", FakeOpenCode())
    notes = []
    cs.write_config(tmp_path / "course", log=notes.append)
    assert any("no free model answered" in n and f"HTTPS_PROXY=http://127.0.0.1:{port}" in n for n in notes)


def test_ai_step_access_denied_is_a_refusal(cs):
    assert "refuse this network or region" in cs.ai_hint("Error: Provider request failed with HTTP 403: Access denied", False)


# ------------------------------------------------------------------ only the free models of Groq, Google and NVIDIA (d-1716fb)
OTHERS = ("groq", "google", "nvidia", "requesty", "zai", "cloudflare-workers-ai", "blablador")


def test_the_course_list_passes_its_own_checks_and_names_free_models(cs):
    doc = json.loads((ROOT / "lib" / "free-ai.json").read_text(encoding="utf-8"))
    assert cs.free_ai_problems(doc) == []
    for pid in OTHERS:
        assert cs.FREE_MODELS[pid] and cs.PROVIDER_API[pid].startswith("https://")
    assert not any("mistral" in m.lower() for ms in cs.FREE_MODELS.values() for m in ms)


@pytest.mark.parametrize("broken,why", [
    ({"free_models": []}, "free_models"), ({"free_models": None}, "free_models"),
    ({"api": "http://x"}, "api must be"), ({"hints": ["no-such"]}, "no hint matches"),
    # a non-string hint or id: refused, never raised (review 2026-12-05)
    ({"hints": [1]}, "hints must be"), ({"hints": [None]}, "hints must be"),
    ({"name": 5}, "name must be"), ({"name": ["x"]}, "name must be"), ({"name": {}}, "name must be"),
    ({"id": 5}, "provider without a valid id"), ({"id": ["groq"]}, "provider without a valid id"),
    # the key goes to this address: only the provider's own host (2026-12-05)
    ({"api": "https://api.groq.com.evil.example/openai/v1"}, "api must be"),
    ({"api": "https://api.groq.com@evil.example/openai/v1"}, "api must be"),
    ({"api": "https://api.groq.com:8443/openai/v1"}, "api must be"),
    # malformed addresses: refused, never a crash (review 2026-12-05: urlsplit raised and stopped every command)
    ({"api": "https://api.groq.com:abc/openai/v1"}, "api must be"),
    ({"api": "https://[bad/openai/v1"}, "api must be"),
    ({"api": "https://api.groq.com:0/openai/v1"}, "api must be"),
    ({"api": "https://user:pw@api.groq.com/openai/v1"}, "api must be"),
    ({"free_models": ["openai/gpt-oss-20b\n"]}, "free_models")])
def test_a_list_without_free_models_is_refused(cs, broken, why):
    doc = json.loads((ROOT / "lib" / "free-ai.json").read_text(encoding="utf-8"))
    for pr in doc["providers"]:
        if pr["id"] == "groq":
            pr.update(broken)
    assert any(why in p for p in cs.free_ai_problems(doc))


@pytest.mark.parametrize("api", ["https://api.groq.com:abc/openai/v1", "https://[bad/openai/v1"])
def test_a_malformed_list_keeps_the_built_in_lists(cs, monkeypatch, tmp_path, api):
    """A free-ai.json the checks cannot read must not stop the setup: the built-in lists stay."""
    doc = json.loads((ROOT / "lib" / "free-ai.json").read_text(encoding="utf-8"))
    for pr in doc["providers"]:
        if pr["id"] == "groq":
            pr["api"] = api
            pr["free_models"] = ["only-in-the-broken-file"]
            pr["hints"] = ["only-in"]
    f = tmp_path / "free-ai.json"
    f.write_text(json.dumps(doc), encoding="utf-8")
    monkeypatch.setattr(cs, "FREE_AI_FILE", f)
    before = (dict(cs.FREE_MODELS), dict(cs.PROVIDER_API))
    cs.load_free_ai()   # must not raise
    assert (cs.FREE_MODELS, cs.PROVIDER_API) == before


def test_a_provider_the_money_guard_does_not_cover_is_refused(cs):
    """A new provider in the list would leave OpenCode's own provider of that name, with its paid models, live."""
    doc = json.loads((ROOT / "lib" / "free-ai.json").read_text(encoding="utf-8"))
    extra = dict(next(pr for pr in doc["providers"] if pr["id"] == "groq"), id="cerebras")
    doc["providers"].append(extra)
    assert any("money guard" in p for p in cs.free_ai_problems(doc))


@pytest.mark.parametrize("version", ["opencode v2.4.4", "1.19.6"])
def test_every_saved_key_shows_only_free_models(cs, monkeypatch, tmp_path, version):
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version=version, answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    for pid in ("openrouter",) + OTHERS:
        save_test_key(cs, pid)
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    cs._OC_MAJOR = None
    assert "not-a-real-key" not in json.dumps(cfg)
    for pid in ("openrouter",) + OTHERS:   # OpenCode 2: the built-in providers are switched off
        assert {"action": "provider.use", "resource": pid, "effect": "deny"} in cfg["policies"]
        # and hidden from the model list on OpenCode 2 only (on 1.x it would hide the whitelisted free models too)
        assert (pid in cfg["disabled_providers"]) is version.startswith("opencode v2")
    assert "github-copilot" in cfg["disabled_providers"]
    for pid in OTHERS:
        assert cfg["provider"][pid]["whitelist"] == cs.FREE_MODELS[pid]                 # OpenCode 1.x's guard
        own = cfg["providers"][f"{pid}-free"]                                            # OpenCode 2's own provider
        assert list(own["models"]) == cs.FREE_MODELS[pid]
        assert own["settings"]["baseURL"] == cs.PROVIDER_API[pid].replace("{account}", ACCOUNT)
        assert own["settings"]["apiKey"].startswith("{file:")
        assert all(m["capabilities"]["tools"] for m in own["models"].values())
    assert list(cfg["providers"]["openrouter-free"]["models"]) == list(OR_FREE)


def test_without_keys_all_four_are_switched_off(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    assert {p["resource"] for p in cfg["policies"] if p["effect"] == "deny"} >= {"openrouter", *OTHERS}
    assert set(cfg.get("providers", {})) <= {cs.KILO_ID} and "provider" not in cfg   # Kilo needs no key


# ------------------------------------------------------------------ Kilo's keyless free gateway, the last lane (d-dc7307)
def test_kilo_is_offered_without_a_key_and_only_its_free_model(cs, monkeypatch, tmp_path):
    """OpenCode 2: our "kilo-free" provider with only kilo-auto/free and no key; OpenCode's own "kilo" provider (451 paid
    models listed from KILO_API_KEY without the guard, 2026-12-10) is denied and switched off; the allow-list has ours."""
    monkeypatch.delenv("MS_NO_KILO", raising=False)
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    kilo = cfg["providers"][cs.KILO_ID]
    assert kilo["settings"] == {"baseURL": "https://ai-gateway.kilo.ai/api/v1"}       # no apiKey: nothing is sent
    assert list(kilo["models"]) == ["kilo-auto/free"] and kilo["models"]["kilo-auto/free"]["capabilities"]["tools"]
    assert {"action": "provider.use", "resource": "kilo", "effect": "deny"} in cfg["policies"]
    assert "kilo" in cfg["disabled_providers"] and cs.KILO_ID in cfg["enabled_providers"]
    assert cs.KILO_ID not in cfg["disabled_providers"]


def test_kilo_can_be_left_out(cs, monkeypatch, tmp_path):
    monkeypatch.setenv("MS_NO_KILO", "1")
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    assert cs.KILO_ID not in cfg.get("providers", {}) and cs.KILO_ID not in cfg["enabled_providers"]
    assert "kilo" in cfg["disabled_providers"]   # OpenCode's own Kilo stays off


@pytest.mark.parametrize("version", ["1.19.6", "1.18.11"])
def test_opencode_1x_gets_no_kilo(cs, monkeypatch, tmp_path, version):
    """The free-AI switch add-on runs only on OpenCode 2, so 1.x gets no Kilo lane."""
    monkeypatch.delenv("MS_NO_KILO", raising=False)
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version=version, answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    cs._OC_MAJOR = None
    assert cs.KILO_ID not in cfg.get("providers", {}) and cs.KILO_ID not in cfg.get("provider", {})


def test_opencode_before_1_19_gets_only_the_whitelists(cs, monkeypatch, tmp_path):
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version="1.18.11", answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    for pid in OTHERS:
        save_test_key(cs, pid)
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    cs._OC_MAJOR = None
    assert "policies" not in cfg and "providers" not in cfg
    assert all(cfg["provider"][pid]["whitelist"] == cs.FREE_MODELS[pid] for pid in OTHERS)


@pytest.mark.parametrize("pid", OTHERS)
def test_pick_never_takes_a_paid_model_of_any_provider(cs, pid):
    free = cs.FREE_MODELS[pid][0]
    hints = dict((p, h) for p, _n, _u, h in cs.PROVIDERS)[pid]
    for prov in (pid, f"{pid}-free"):
        paid = [f"{prov}/{h}-paid-model" for h in hints]     # paid models that match every hint
        assert cs.pick(paid, hints) is None
        assert cs.pick(paid + [f"{prov}/{free}"], hints + [free]) == f"{prov}/{free}"
    assert cs.pick([f"other/{free}"], [free]) is None         # an unknown provider is never used


@pytest.mark.parametrize("version,want", [("opencode v2.4.4", "groq-free"), ("1.19.6", "groq")])
def test_key_check_lists_our_free_provider_on_opencode_2(cs, monkeypatch, version, want):
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version=version))
    assert cs.catalog_id("groq") == want
    cs._OC_MAJOR = None


# ------------------------------------------------------------------ providers piloted 2026-12-07: Requesty, Z.ai, Workers AI
# Each model below fixed a real bug with OpenCode 2.4.5 (a buggy stats.py, its test run afterwards by the pilot, the test
# file unchanged; tmp/provider-pilot, 2026-12-07): requesty nvidia/nemotron-3-ultra-550b-a55b 172 s, zai glm-4.7-flash
# 202 s, cloudflare-workers-ai @cf/zai-org/glm-4.7-flash 83 s. Failed and NOT offered: requesty google/gemma-4-31b-it
# (rate-limited 11 times), cloudflare-workers-ai @cf/openai/gpt-oss-120b (refuses OpenCode's message format).
# Blablador, 2026-12-22, OpenCode 2.6.6: alias-code 189, 133, 192 and 127 s, alias-large 213 and 116 s. alias-fast passed too but is NOT
# offered: one of its two runs rewrote the whole file and made the mean of an empty list 0.
PILOTED = {"requesty": ["nvidia/nemotron-3-ultra-550b-a55b"], "zai": ["glm-4.7-flash"],
           "cloudflare-workers-ai": ["@cf/zai-org/glm-4.7-flash"], "blablador": ["alias-code", "alias-large"]}
# OpenCode's own providers that read the same key (OpenCode's catalogue, models.dev "env", 2026-12-07): a student who
# sets ZHIPU_API_KEY also gets zhipuai's paid models, so each must be switched off with the one we offer
SAME_KEY = {"requesty": ["requesty"], "zai": ["zai", "zai-coding-plan", "zhipuai", "zhipuai-coding-plan"],
            "cloudflare-workers-ai": ["cloudflare-workers-ai", "cloudflare-ai-gateway"]}
ACCOUNT = "0123456789abcdef0123456789abcdef"   # the shape of a Cloudflare account ID (32 hex digits); not a real one


def save_test_key(cs, pid):
    cs.save_key(pid, f"{pid}-test-not-a-real-key")
    if pid in getattr(cs, "ACCOUNT_PROVIDERS", ()):
        assert cs.save_account(pid, ACCOUNT)


def test_the_piloted_providers_are_offered_with_only_their_tested_models(cs):
    ids = [p for p, _n, _u, _h in cs.PROVIDERS]
    for pid, models in PILOTED.items():
        assert pid in ids and cs.FREE_MODELS.get(pid) == models, pid
    for pid, _n, url, hints in cs.PROVIDERS:   # every key page is https and every hint finds a free model
        assert url.startswith("https://") and (pid == "openrouter" or cs.pick([f"{pid}/{m}" for m in cs.FREE_MODELS[pid]], hints))


def test_blablador_prefers_alias_code_and_states_its_limits(cs):
    hints = dict((p, h) for p, _n, _u, h in cs.PROVIDERS)["blablador"]
    listed = ["blablador-free/alias-fast", "blablador-free/alias-large", "blablador-free/alias-code"]
    assert cs.picks(listed, hints, 3) == ["blablador-free/alias-code", "blablador-free/alias-large"]   # never alias-fast
    assert cs.PROVIDERS[-1][0] == "blablador"   # up about 90% of the time: after every other service
    v1, v2 = cs.free_provider("blablador", "{file:x}")
    for m in cs.FREE_MODELS["blablador"]:
        assert v1["models"][m]["limit"] == v2["models"][m]["limit"] == cs.MODEL_LIMITS["blablador"][m]
    assert v1["options"]["baseURL"] == v2["settings"]["baseURL"] == "https://api.blablador.fz-juelich.de/v1"


def test_the_built_in_lists_offer_what_the_course_list_offers(cs, tmp_path):
    """The lists used when lib/free-ai.json is damaged or missing name the same providers, models and addresses."""
    copy = tmp_path / "builtin" / "course_setup.py"   # no free-ai.json beside it: the built-in lists stay
    copy.parent.mkdir()
    shutil.copyfile(CS_PATH, copy)
    spec = importlib.util.spec_from_file_location("course_setup_builtin", copy)
    built = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(built)
    doc = json.loads((ROOT / "lib" / "free-ai.json").read_text(encoding="utf-8"))
    others = [p for p in doc["providers"] if p["id"] != "openrouter"]
    assert [p for p, _n, _u, _h in built.PROVIDERS] == [p["id"] for p in doc["providers"]]
    assert built.FREE_MODELS == {p["id"]: p["free_models"] for p in others}
    assert built.PROVIDER_API == {p["id"]: p["api"] for p in others}


@pytest.mark.parametrize("pid", list(SAME_KEY))
def test_every_provider_reading_the_same_key_is_switched_off(cs, pid):
    for other in SAME_KEY[pid]:
        assert {"action": "provider.use", "resource": other, "effect": "deny"} in cs.deny_policies(), other
        assert other in cs.v2_disabled_providers(), other


def _catalogue():
    """OpenCode's provider catalogue (its cached copy of models.dev, else models.dev itself); None when unreadable."""
    import urllib.request
    for src in (pathlib.Path.home() / ".cache" / "opencode" / "models.json", "https://models.dev/api.json"):
        try:
            if isinstance(src, pathlib.Path):
                return json.loads(src.read_text(encoding="utf-8"))
            with urllib.request.urlopen(urllib.request.Request(src, headers={"User-Agent": "freeAIsetup-test"}),
                                        timeout=30) as r:
                return json.load(r)
        except Exception:
            continue
    return None


def test_every_provider_sharing_a_key_with_an_offered_one_is_switched_off(cs):
    """The class (2026-12-07): OpenCode offers paid models from ANY of its providers whose key variable the student set.
    For every provider the course offers, each OpenCode provider reading one of the same variables must be switched off."""
    cat = _catalogue()
    if not cat:
        pytest.skip("OpenCode's catalogue could not be read (no cache, offline): the same-key check did not run")
    by_env: dict[str, set] = {}
    for p, v in cat.items():
        for e in v.get("env", []) if isinstance(v, dict) else []:
            by_env.setdefault(e, set()).add(p)
    # one OpenCode's catalogue gains later must leave CUSTOM_PROVIDERS and get its same-key providers switched off
    assert not [p for p in cs.CUSTOM_PROVIDERS if p in cat]
    offered = [p for p, _n, _u, _h in cs.PROVIDERS if p not in cs.CUSTOM_PROVIDERS]
    missing = {p: sorted(q for e in cat.get(p, {}).get("env", []) for q in by_env[e] if q not in cs.GUARDED_PROVIDERS)
               for p in offered}
    assert all(p in cat for p in offered), [p for p in offered if p not in cat]
    assert not any(missing.values()), missing


def test_workers_ai_without_its_account_id_is_left_out_and_said(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    cs.save_key("cloudflare-workers-ai", "cf-test-not-a-real-key")
    notes = []
    cfg = json.loads(cs.write_config(tmp_path / "course", log=notes.append).read_text(encoding="utf-8"))
    assert "cloudflare-workers-ai-free" not in cfg.get("providers", {})
    assert any("Account ID" in n for n in notes), notes
    assert "cloudflare-workers-ai" in cfg["disabled_providers"]


@pytest.mark.parametrize("version", ["opencode v2.4.5", "1.19.6"])
def test_workers_ai_address_carries_the_students_account_id(cs, monkeypatch, tmp_path, version):
    cs._OC_MAJOR = None
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version=version, answers={"opencode/deepseek-v4.1-flash-free": PONG}))
    save_test_key(cs, "cloudflare-workers-ai")
    cfg = json.loads(cs.write_config(tmp_path / "course", log=lambda m: None).read_text(encoding="utf-8"))
    cs._OC_MAJOR = None
    url = f"https://api.cloudflare.com/client/v4/accounts/{ACCOUNT}/ai/v1"
    v1 = cfg["provider"]["cloudflare-workers-ai"]
    assert v1["whitelist"] == PILOTED["cloudflare-workers-ai"] and v1["options"]["baseURL"] == url
    own = cfg["providers"]["cloudflare-workers-ai-free"]
    assert own["settings"]["baseURL"] == url and list(own["models"]) == PILOTED["cloudflare-workers-ai"]
    assert "{account}" not in json.dumps(cfg)


@pytest.mark.parametrize("bad", ["", "abc", "../../evil", ACCOUNT + "/x", ACCOUNT[:-1] + "g", ACCOUNT + "0",
                                 "https://evil.example/" + ACCOUNT])
def test_a_malformed_account_id_is_refused(cs, bad):
    assert cs.save_account("cloudflare-workers-ai", bad) is False
    assert cs.account_of("cloudflare-workers-ai") is None


def test_an_account_id_pasted_with_spaces_or_capitals_is_kept(cs):
    assert cs.save_account("cloudflare-workers-ai", "  " + ACCOUNT.upper() + "\n")
    assert cs.account_of("cloudflare-workers-ai") == ACCOUNT


def test_key_check_names_a_missing_account_id(cs, monkeypatch, tmp_path):
    monkeypatch.setattr(cs, "sh", FakeOpenCode(listed=[]))
    cs.save_key("cloudflare-workers-ai", "cf-test-not-a-real-key")
    t = cs.Table()
    with contextlib.redirect_stdout(io.StringIO()):
        cs.test_keys(tmp_path, t, lambda *a: None)
    rows = [r for r in t.rows if r[1].startswith("Key:")]
    assert len(rows) == 1 and rows[0][0] == "WARN" and "Account ID" in rows[0][2], rows


def test_key_wizard_offers_every_provider_and_asks_workers_ai_for_its_account(cs, monkeypatch, tmp_path):
    asked, opened = [], []
    answers = iter(["n", "y"])   # OpenRouter: no; other services: yes

    def ask(prompt):
        asked.append(prompt)
        if "Account ID" in prompt:
            return ACCOUNT
        return next(answers, "")
    monkeypatch.setattr(cs, "ask", ask)
    monkeypatch.setattr(cs.getpass, "getpass", lambda prompt="": "cf-test-key" if "Cloudflare" in prompt else "")
    monkeypatch.setattr(cs.webbrowser, "open", lambda url: opened.append(url))
    monkeypatch.setattr(cs, "write_config", lambda course, log=print: None)
    with contextlib.redirect_stdout(io.StringIO()):
        cs.key_wizard(tmp_path / "course")
    more = next(a for a in asked if "other free services" in a)
    assert all(n.split(" (")[0] in more for p, n, _u, _h in cs.PROVIDERS if p != "openrouter"), more
    assert sorted(opened) == sorted(u for p, _n, u, _h in cs.PROVIDERS if p != "openrouter")
    assert cs.account_of("cloudflare-workers-ai") == ACCOUNT
    assert cs.key_path("cloudflare-workers-ai").read_text(encoding="utf-8") == "cf-test-key"


@pytest.mark.parametrize("pid", ["openrouter", *OTHERS])
def test_key_check_does_not_depend_on_opencodes_model_listing(cs, monkeypatch, tmp_path, pid):
    """OpenCode 2.4.5 lists the course folder's own providers in only some listings (2026-12-07, e2e: requesty-free in 2
    of 6, and the key check's 8 listings all missed it). The models of our "<id>-free" providers are the ones the setup
    wrote into the course settings, so the key check takes them from there and asks the model itself."""
    cs._OC_MAJOR = None
    course = tmp_path / "course"
    monkeypatch.setattr(cs, "sh", FakeOpenCode(version="opencode v2.4.5", listed=["opencode/deepseek-v4.1-flash-free"],
                                               answers={"opencode/deepseek-v4.1-flash-free": PONG, KEY_MODELS[pid]: PONG}))
    save_test_key(cs, pid)
    cs.write_config(course, log=lambda m: None)
    t = cs.Table()
    with contextlib.redirect_stdout(io.StringIO()):
        cs.test_keys(course, t, lambda *a: None)
    cs._OC_MAJOR = None
    rows = [r for r in t.rows if r[1].startswith("Key:")]
    assert len(rows) == 1 and rows[0][0] == "OK" and KEY_MODELS[pid] in rows[0][2], rows


# OpenCode 2.4.5 leaves our own "<id>-free" providers out of most model listings (2026-12-07: 2 of 6). The key check and
# the final check take their models from the course settings first (written_models); review 2026-12-09 found the final
# check still asked only the listing.
def _course_with_requesty(cs, tmp_path):
    course = tmp_path / "course"
    (course / "check").mkdir(parents=True)
    (course / "opencode.json").write_text(json.dumps(
        {"providers": {"requesty-free": {"models": {m: {} for m in PILOTED["requesty"]}}}}), encoding="utf-8")
    cs.save_key("requesty", "rq-test-not-a-real-key")
    return course


def test_written_models_reads_only_our_own_free_providers(cs, tmp_path):
    course = _course_with_requesty(cs, tmp_path)
    assert cs.written_models(course, "requesty-free") == ["requesty-free/" + PILOTED["requesty"][0]]
    assert cs.written_models(course, "requesty") == []            # OpenCode's own provider: never from the file
    assert cs.written_models(course, "zai-free") == []            # not written
    assert cs.written_models(tmp_path / "nowhere", "requesty-free") == []


def test_final_check_tries_a_saved_key_whose_provider_the_listing_left_out(cs, monkeypatch, tmp_path):
    monkeypatch.setattr("time.sleep", lambda s: None)
    cs._OC_MAJOR = None
    limit = (1, "Error: Free usage limit reached. Connect a provider")
    fake = FakeOpenCode(answers={m: limit for m in LISTED if m.startswith("opencode/")})   # listing has no requesty-free
    monkeypatch.setattr(cs, "sh", fake)
    course = _course_with_requesty(cs, tmp_path)
    with contextlib.redirect_stdout(io.StringIO()):
        cs.check(course, False, tmp_path / "log.txt", ())
    cs._OC_MAJOR = None
    # the final check's own task only (the key check's PONG question asks the same model)
    tried = [c[c.index("-m") + 1] for c in fake.runs() if "-m" in c and "check-task.md" in c[-1]]
    assert "requesty-free/" + PILOTED["requesty"][0] in tried, tried
