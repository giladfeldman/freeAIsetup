"""The key test tries the next free model of a provider before saying a saved key did not answer (d-ea7e4c).

On OpenCode 2 the "<id>-free" providers list the course settings as written, so a withdrawn or busy first choice made
a good key look broken. The key test now tries up to KEY_MODEL_TRIES free models, and stops at once when the answer
is about the key or the network (a wrong key, a refused region, no connection), where another model cannot help.
"""
import importlib.util
import pathlib

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
MODELS = ["groq-free/openai/gpt-oss-120b", "groq-free/openai/gpt-oss-20b", "groq-free/qwen/qwen3.8-27b",
          "groq-free/llama-4-free-extra"]


@pytest.fixture
def cs(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "xdg"))
    spec = importlib.util.spec_from_file_location("course_setup_key_retry", ROOT / "lib" / "course_setup.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    mod.KEY_DIR = tmp_path / "keys"
    mod.KEY_DIR.mkdir()
    (mod.KEY_DIR / "groq").write_text("gsk_test", encoding="utf-8")
    monkeypatch.setattr(mod, "key_path", lambda pid: mod.KEY_DIR / pid)
    monkeypatch.setattr(mod, "PROVIDERS", [("groq", "Groq", "https://console.groq.com/keys", ["gpt-oss", "qwen", "llama"])])
    monkeypatch.setattr(mod, "written_models", lambda course, cid, record=None: list(MODELS))
    monkeypatch.setattr(mod, "is_free_model", lambda m: True)
    monkeypatch.setattr(mod, "FALLBACK_FILE", tmp_path / "fallback.json")
    monkeypatch.setattr(mod, "oc_major", lambda: 2)
    monkeypatch.setattr(mod, "list_models", lambda provider, cwd, record=None: [])   # OpenCode lists no own-count model
    return mod


def run(cs, tmp_path, monkeypatch, answers):
    """answers: model -> what OpenCode printed. Returns (backups, models tried, table rows)."""
    tried = []

    def sh(cmd, cwd=None, timeout=None):
        model = cmd[cmd.index("-m") + 1]
        tried.append(model)
        return 0, answers.get(model, "Error: the service is busy, try later")

    monkeypatch.setattr(cs, "sh", sh)
    monkeypatch.setattr(cs, "oc", lambda a, b, **k: ["opencode", *a, *b])
    t = cs.Table()
    backups = cs.test_keys(tmp_path, t, lambda *a: None)
    return backups, tried, [r for r in t.rows if r[1] == "Key: Groq"]


@pytest.mark.parametrize("first", ["Error: Model unavailable: groq-free/openai/gpt-oss-120b",
                                   "Error: the service is busy, try later", "ProviderModelNotFoundError: model not found"])
def test_a_first_model_that_fails_is_followed_by_the_next(cs, tmp_path, monkeypatch, first):
    backups, tried, rows = run(cs, tmp_path, monkeypatch, {MODELS[0]: first, MODELS[1]: "PONG"})
    assert tried == MODELS[:2]
    assert rows[0][0] == "OK" and MODELS[1] in rows[0][2]
    assert [b["modelID"] for b in backups] == ["openai/gpt-oss-20b"]


@pytest.mark.parametrize("first", ["Error: 401 Unauthorized: invalid API key", "Error: 403 Forbidden",
                                   "Error: this model is not available in your region",
                                   "Error: fetch failed: ECONNREFUSED 127.0.0.1:7890"])
def test_a_key_or_network_refusal_is_not_retried(cs, tmp_path, monkeypatch, first):
    backups, tried, rows = run(cs, tmp_path, monkeypatch, {MODELS[0]: first, MODELS[1]: "PONG"})
    assert tried == MODELS[:1] and backups == [] and rows[0][0] == "WARN"


def test_at_most_a_few_models_are_tried(cs, tmp_path, monkeypatch):
    backups, tried, rows = run(cs, tmp_path, monkeypatch, {})
    assert tried == MODELS[:cs.KEY_MODEL_TRIES] and cs.KEY_MODEL_TRIES == 3
    assert backups == [] and rows[0][0] == "WARN" and "did not answer" in rows[0][2]


def test_a_first_model_that_answers_is_the_only_one_tried(cs, tmp_path, monkeypatch):
    backups, tried, rows = run(cs, tmp_path, monkeypatch, {MODELS[0]: "PONG"})
    assert tried == MODELS[:1] and rows[0][0] == "OK"


# --- OpenCode free models with their own daily count (d-01bb85): SubQ Savant 1.4 Free ("own daily request limit", no
# training: opencode.ai/docs/zen, read 2026-12-10) is the last backup, after the student's own accounts
SUBQ = "opencode/subq-savant-1.4-free"


@pytest.mark.parametrize("listed,answers,want", [
    (True, True, True), (False, True, False), (True, False, False)], ids=["listed and answers", "not listed", "no answer"])
def test_an_own_count_free_model_is_the_last_backup(cs, tmp_path, monkeypatch, listed, answers, want):
    monkeypatch.setattr(cs, "list_models", lambda provider, cwd, record=None:
                        ["opencode/deepseek-v4.1-flash-free"] + ([SUBQ] if listed else []) if provider == "opencode" else [])
    backups, tried, rows = run(cs, tmp_path, monkeypatch, {MODELS[0]: "PONG", **({SUBQ: "PONG"} if answers else {})})
    assert backups[0]["modelID"] == "openai/gpt-oss-120b"   # the student's own account first
    own = [b for b in backups if b.get("own_limit")]
    assert (own == [{"providerID": "opencode", "modelID": "subq-savant-1.4-free", "name": cs.OWN_LIMIT_FREE[SUBQ],
                     "free": True, "own_limit": True}]) is want
    assert (backups[-1]["modelID"] == "subq-savant-1.4-free") is want


MUSE = "opencode/muse-ember-1.1-free"
REFUSALS = ["Error: this model is not available in your region", "Error: 403 Forbidden",
            "Error: Upstream request failed: Model is unavailable.", "Error: Free usage limit reached"]


@pytest.mark.parametrize("listed,answer,want", [(True, "PONG", True), (False, "PONG", False),
                                                *[(True, r, False) for r in REFUSALS]])
def test_muse_ember_is_a_backup_only_where_it_answers(cs, tmp_path, monkeypatch, listed, answer, want):
    """OpenCode offers it "only in certain regions": the student's own computer decides, after SubQ Savant."""
    monkeypatch.setattr(cs, "list_models", lambda provider, cwd, record=None:
                        [SUBQ] + ([MUSE] if listed else []) if provider == "opencode" else [])
    backups, tried, rows = run(cs, tmp_path, monkeypatch, {MODELS[0]: "PONG", SUBQ: "PONG", MUSE: answer})
    assert (MUSE in tried) is listed
    assert [b["modelID"] for b in backups] == ["openai/gpt-oss-120b", "subq-savant-1.4-free"] + \
        (["muse-ember-1.1-free"] if want else [])
    assert not [r for r in rows if r[0] == "WARN"]   # a refusal is no problem the student has to solve


def test_muse_ember_is_never_a_first_choice(cs):
    assert MUSE not in cs.DEFAULT_MODEL_PREFERENCE
    # nor by the order OpenCode lists them in: every other free model is tried before the two backups
    other = "opencode/some-new-model-free"
    first = [m for m in cs.DEFAULT_MODEL_PREFERENCE][:1]
    assert cs.free_model_candidates([MUSE, SUBQ, other] + first) == first + [other, SUBQ, MUSE]
    # and they are still tried when more main models are listed than the setup tries (all of those may be down)
    many = [f"opencode/new-{i}-free" for i in range(cs.FREE_MODEL_TRIES + 2)]
    got = cs.free_model_candidates([MUSE, *many, SUBQ])
    assert got == many[:cs.FREE_MODEL_TRIES] + [SUBQ, MUSE]


def test_a_codespace_without_an_own_account_is_still_told_to_connect_one(cs, tmp_path, monkeypatch):
    (cs.KEY_DIR / "groq").unlink()
    monkeypatch.setenv("CODESPACES", "true")
    monkeypatch.setattr(cs, "list_models", lambda provider, cwd, record=None: [SUBQ])
    tried = []
    monkeypatch.setattr(cs, "sh", lambda cmd, cwd=None, timeout=None: (tried.append(cmd), (0, "PONG"))[1])
    monkeypatch.setattr(cs, "oc", lambda a, b, **k: ["opencode", *a, *b])
    t = cs.Table()
    backups = cs.test_keys(tmp_path, t, lambda *a: None)
    assert [b["modelID"] for b in backups] == ["subq-savant-1.4-free"]
    switch = [r for r in t.rows if r[1] == "Automatic AI switch"][0]
    assert switch[0] == "WARN" and "connect one" in switch[2]


# --- Kilo's keyless free gateway (d-dc7307): the very last backup, marked shared (its count is per internet address), and
# never counted as the student's own account
KILO = "kilo-free/kilo-auto/free"


@pytest.mark.parametrize("written,answers,want", [
    (True, True, True), (False, True, False), (True, False, False)], ids=["written and answers", "not written", "no answer"])
def test_kilo_is_the_very_last_backup(cs, tmp_path, monkeypatch, written, answers, want):
    monkeypatch.setattr(cs, "written_models", lambda course, cid, record=None:
                        ([KILO] if written else []) if cid == cs.KILO_ID else list(MODELS))
    monkeypatch.setattr(cs, "list_models", lambda provider, cwd, record=None: [SUBQ] if provider == "opencode" else [])
    backups, tried, rows = run(cs, tmp_path, monkeypatch,
                               {MODELS[0]: "PONG", SUBQ: "PONG", **({KILO: "PONG"} if answers else {})})
    assert (KILO in tried) is written
    kilo = [b for b in backups if b["providerID"] == cs.KILO_ID]
    assert (kilo == [{"providerID": "kilo-free", "modelID": "kilo-auto/free", "name": cs.KILO_LABEL, "free": True,
                      "shared": True}]) is want
    assert [b["modelID"] for b in backups][:2] == ["openai/gpt-oss-120b", "subq-savant-1.4-free"]
    assert (backups[-1]["providerID"] == cs.KILO_ID) is want


def test_kilo_alone_is_not_an_own_account(cs, tmp_path, monkeypatch):
    (cs.KEY_DIR / "groq").unlink()
    monkeypatch.setenv("CODESPACES", "true")
    monkeypatch.setattr(cs, "written_models", lambda course, cid, record=None: [KILO] if cid == cs.KILO_ID else [])
    monkeypatch.setattr(cs, "sh", lambda cmd, cwd=None, timeout=None: (0, "PONG"))
    monkeypatch.setattr(cs, "oc", lambda a, b, **k: ["opencode", *a, *b])
    t = cs.Table()
    backups = cs.test_keys(tmp_path, t, lambda *a: None)
    assert [b["providerID"] for b in backups] == [cs.KILO_ID]
    switch = [r for r in t.rows if r[1] == "Automatic AI switch"][0]
    assert switch[0] == "WARN" and "connect one" in switch[2]


def test_the_student_is_told_at_setup_that_kilo_is_shared_and_may_keep_prompts(cs, tmp_path, monkeypatch):
    monkeypatch.setattr(cs, "written_models", lambda course, cid, record=None: [KILO] if cid == cs.KILO_ID else [])
    monkeypatch.setattr(cs, "sh", lambda cmd, cwd=None, timeout=None: (0, "PONG"))
    monkeypatch.setattr(cs, "oc", lambda a, b, **k: ["opencode", *a, *b])
    t = cs.Table()
    cs.test_keys(tmp_path, t, lambda *a: None)
    row = [r for r in t.rows if r[1] == "Last-resort AI backup"]
    assert len(row) == 1 and "shared" in row[0][2] and "keep" in row[0][2]


def test_a_service_that_stays_silent_is_not_waited_for_a_third_time(cs, tmp_path, monkeypatch):
    """Each silent model costs 3 minutes: two of them mean the service is down (outside audit 2026-12-27, N10)."""
    tried = []
    monkeypatch.setattr(cs, "sh", lambda cmd, cwd=None, timeout=None: (tried.append(cmd[cmd.index("-m") + 1]), (124, ""))[1])
    monkeypatch.setattr(cs, "oc", lambda a, b, **k: ["opencode", *a, *b])
    t = cs.Table()
    cs.test_keys(tmp_path, t, lambda *a: None)
    row = [r for r in t.rows if r[1] == "Key: Groq"][0]
    assert tried == MODELS[:2] and row[0] == "WARN" and "2 free model(s) tried" in row[2]


def test_a_backup_named_in_the_course_list_stays_reachable_and_last(cs, monkeypatch):
    many = [f"opencode/new-{i}-free" for i in range(cs.FREE_MODEL_TRIES + 2)]
    monkeypatch.setattr(cs, "DEFAULT_MODEL_PREFERENCE", [*many, MUSE])
    assert cs.free_model_candidates([*many, MUSE, SUBQ]) == many[:cs.FREE_MODEL_TRIES] + [SUBQ, MUSE]


def test_only_the_shared_free_models_are_skipped_after_a_limit_refusal(cs):
    assert cs.shares_free_count(None) and cs.shares_free_count("opencode/mimo-v2.6-flash-free")
    assert not any(cs.shares_free_count(m) for m in (SUBQ, MUSE, "groq-free/openai/gpt-oss-20b"))
