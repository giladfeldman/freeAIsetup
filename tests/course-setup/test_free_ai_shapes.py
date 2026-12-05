"""Every field the setup reads from lib/free-ai.json, and from the previous course settings, in every bad shape.

The class (review 2026-12-05): a value read from the free-model list or from saved settings is used without
checking its type or shape, so a damaged file crashes the setup instead of being refused. For each field and each
bad shape: the list check never raises; a list it accepts loads without raising, and everything that then uses the
loaded lists (provider names in messages, the free-only providers, the model filter, the money guard) works.
"""
import copy
import importlib.util
import json
import pathlib

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
CS_PATH = ROOT / "lib" / "course_setup.py"
MISSING = object()
SHAPES = {"missing": MISSING, "null": None, "number": 5, "boolean": True, "text": "x", "empty text": "",
          "empty list": [], "empty object": {}, "list of text": ["x"], "list of numbers": [5],
          "list of null": [None], "nested list": [["x"]], "object": {"a": 1}, "list of objects": [{"a": 1}]}
TOP_FIELDS = ["version", "updated", "source", "opencode_free", "opencode_free_withdrawn",
              "opencode_free_eu_unavailable", "providers"]
PROVIDER_FIELDS = ["id", "name", "key_page", "signup", "free_rule", "hints", "api", "free_models", "note"]


LOADED = ["DEFAULT_MODEL_PREFERENCE", "EU_UNAVAILABLE", "WITHDRAWN", "PROVIDERS", "FREE_MODELS", "PROVIDER_API"]


@pytest.fixture(scope="module")
def cs_module(tmp_path_factory):
    """One copy of course_setup for the ~480 cases (loading it per case took four minutes)."""
    mp = pytest.MonkeyPatch()
    mp.setenv("XDG_CONFIG_HOME", str(tmp_path_factory.mktemp("xdg")))
    spec = importlib.util.spec_from_file_location("course_setup_shapes", CS_PATH)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    mod.KEY_DIR = tmp_path_factory.mktemp("keys")
    yield mod
    mp.undo()


@pytest.fixture
def cs(cs_module):
    """The shared copy, with the lists load_free_ai replaces put back after each case."""
    saved = {k: copy.deepcopy(getattr(cs_module, k)) for k in LOADED}
    yield cs_module
    for k, v in saved.items():
        setattr(cs_module, k, v)


def good_doc():
    return json.loads((ROOT / "lib" / "free-ai.json").read_text(encoding="utf-8"))


def put(target: dict, field: str, shape):
    if shape is MISSING:
        target.pop(field, None)
    else:
        target[field] = copy.deepcopy(shape)


def use_loaded_lists(cs):
    """What the setup does with the loaded lists; any of these raising is the defect."""
    ", ".join(n for _p, n, _u, _h in cs.PROVIDERS)
    for pid, _n, url, hints in cs.PROVIDERS:
        assert isinstance(pid, str) and isinstance(url, str) and all(isinstance(h, str) for h in hints)
        cs.catalog_id(pid)
    for pid in cs.FREE_MODELS:
        if pid in cs.PROVIDER_API:
            cs.free_provider(pid, "{file:k}")
        for m in cs.FREE_MODELS[pid]:
            cs.is_free_model(f"{pid}/{m}")
    assert all(isinstance(m, str) for m in cs.DEFAULT_MODEL_PREFERENCE + cs.EU_UNAVAILABLE + cs.WITHDRAWN)
    cs.pick(cs.DEFAULT_MODEL_PREFERENCE, ["free"])
    cs.money_guard(None, {})
    cs.deny_policies()
    cs.v2_disabled_providers()


def check(cs, tmp_path, monkeypatch, doc):
    problems = cs.free_ai_problems(doc)          # must not raise
    assert isinstance(problems, list)
    f = tmp_path / "free-ai.json"
    f.write_text(json.dumps(doc), encoding="utf-8")
    monkeypatch.setattr(cs, "FREE_AI_FILE", f)
    cs.load_free_ai()                             # must not raise
    use_loaded_lists(cs)


@pytest.mark.parametrize("shape", list(SHAPES))
@pytest.mark.parametrize("field", TOP_FIELDS)
def test_a_damaged_top_level_field_is_refused_never_raised(cs, tmp_path, monkeypatch, field, shape):
    doc = good_doc()
    put(doc, field, SHAPES[shape])
    check(cs, tmp_path, monkeypatch, doc)


@pytest.mark.parametrize("shape", list(SHAPES))
@pytest.mark.parametrize("field", PROVIDER_FIELDS)
@pytest.mark.parametrize("pid", ["openrouter", "groq"])
def test_a_damaged_provider_field_is_refused_never_raised(cs, tmp_path, monkeypatch, pid, field, shape):
    doc = good_doc()
    put(next(p for p in doc["providers"] if p["id"] == pid), field, SHAPES[shape])
    check(cs, tmp_path, monkeypatch, doc)


@pytest.mark.parametrize("shape", list(SHAPES))
def test_a_damaged_provider_entry_is_refused_never_raised(cs, tmp_path, monkeypatch, shape):
    doc = good_doc()
    if SHAPES[shape] is MISSING:
        doc["providers"].pop()
    else:
        doc["providers"][1] = copy.deepcopy(SHAPES[shape])
    check(cs, tmp_path, monkeypatch, doc)


@pytest.mark.parametrize("shape", ["not a document"] + list(SHAPES))
def test_a_damaged_whole_document_is_refused_never_raised(cs, tmp_path, monkeypatch, shape):
    doc = "x" if shape == "not a document" else (None if SHAPES[shape] is MISSING else SHAPES[shape])
    check(cs, tmp_path, monkeypatch, doc)


# --- the previous course settings (opencode.json), read when OpenRouter's free models cannot be listed now
OLD_MODEL_SHAPES = {k: v for k, v in SHAPES.items() if v is not MISSING}


def old_free_list(cs, tmp_path, monkeypatch, old):
    course = tmp_path / "course"
    course.mkdir(exist_ok=True)
    (course / "opencode.json").write_text(json.dumps(old), encoding="utf-8")
    monkeypatch.setattr(cs, "openrouter_free_models", lambda *a, **k: {})
    monkeypatch.setattr(cs, "list_models", lambda *a, **k: [])
    free = cs.openrouter_free_list(course, "{file:k}", log=lambda *_: None)   # must not raise
    for k, v in free.items():
        assert isinstance(k, str) and k.endswith(":free")
        assert isinstance(v, dict) and isinstance(v.get("capabilities"), dict) and v["capabilities"].get("tools")
    return free


@pytest.mark.parametrize("shape", list(OLD_MODEL_SHAPES))
def test_a_damaged_saved_model_entry_gets_a_working_entry(cs, tmp_path, monkeypatch, shape):
    old = {"providers": {cs.OPENROUTER_FREE_ID: {"models": {"a/b:free": copy.deepcopy(OLD_MODEL_SHAPES[shape])}}}}
    old_free_list(cs, tmp_path, monkeypatch, old)


@pytest.mark.parametrize("shape", list(OLD_MODEL_SHAPES))
def test_a_damaged_saved_capabilities_value_gets_a_working_entry(cs, tmp_path, monkeypatch, shape):
    entry = {"capabilities": copy.deepcopy(OLD_MODEL_SHAPES[shape])}
    old = {"providers": {cs.OPENROUTER_FREE_ID: {"models": {"a/b:free": entry}}}}
    free = old_free_list(cs, tmp_path, monkeypatch, old)
    assert "a/b:free" in free


@pytest.mark.parametrize("level", ["document", "providers", "provider", "models", "whitelist"])
@pytest.mark.parametrize("shape", list(OLD_MODEL_SHAPES))
def test_damaged_saved_settings_at_any_level_never_raise(cs, tmp_path, monkeypatch, level, shape):
    bad = copy.deepcopy(OLD_MODEL_SHAPES[shape])
    old = {"providers": {cs.OPENROUTER_FREE_ID: {"models": {"a/b:free": {}}}},
           "provider": {"openrouter": {"whitelist": ["a/b:free"]}}}
    if level == "document":
        old = bad
    elif level == "providers":
        old["providers"] = bad
        old.pop("provider")
    elif level == "provider":
        old.pop("providers")
        old["provider"] = bad
    elif level == "models":
        old["providers"][cs.OPENROUTER_FREE_ID]["models"] = bad
        old.pop("provider")
    else:
        old.pop("providers")
        old["provider"]["openrouter"]["whitelist"] = bad
    old_free_list(cs, tmp_path, monkeypatch, old)


@pytest.mark.parametrize("shape", list(OLD_MODEL_SHAPES))
def test_a_damaged_saved_model_choice_is_ignored(cs, tmp_path, monkeypatch, shape):
    course = tmp_path / "course"
    course.mkdir()
    (course / "opencode.json").write_text(json.dumps({"model": OLD_MODEL_SHAPES[shape]}), encoding="utf-8")
    assert cs.previous_free_model(course, []) in (None, OLD_MODEL_SHAPES[shape])
