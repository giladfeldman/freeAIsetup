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
        # as write_config: a provider whose address needs an account ID that is not saved is left out
        if pid in cs.PROVIDER_API and cs.provider_api(pid):
            cs.free_provider(pid, "{file:k}")
        for m in cs.FREE_MODELS[pid]:
            cs.is_free_model(f"{pid}/{m}")
    assert all(isinstance(m, str) for m in cs.DEFAULT_MODEL_PREFERENCE + cs.EU_UNAVAILABLE + cs.WITHDRAWN)
    cs.pick(cs.DEFAULT_MODEL_PREFERENCE, ["free"])
    cs.money_guard(None, {})
    assert cs.free_model_candidates(cs.DEFAULT_MODEL_PREFERENCE)   # a free model is always left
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


# --- empty or blank entries in every list that names models or providers (an empty withdrawn entry matched every
# model, so no free model was offered: review 2026-12-05)
BLANKS = {"empty text": "", "spaces": "   ", "tab": "\t", "newline": "\n"}
LIST_FIELDS = [(None, "opencode_free"), (None, "opencode_free_withdrawn"), (None, "opencode_free_eu_unavailable"),
               ("groq", "hints"), ("groq", "free_models"), ("openrouter", "hints")]


@pytest.mark.parametrize("alone", [True, False], ids=["alone", "among good entries"])
@pytest.mark.parametrize("blank", list(BLANKS))
@pytest.mark.parametrize("where,field", LIST_FIELDS)
def test_a_blank_entry_in_a_name_list_is_refused(cs, where, field, blank, alone):
    doc = good_doc()
    target = doc if where is None else next(p for p in doc["providers"] if p["id"] == where)
    target[field] = [BLANKS[blank]] if alone else list(target.get(field) or []) + [BLANKS[blank]]
    assert cs.free_ai_problems(doc), f"{field} with {blank!r} was accepted"


@pytest.mark.parametrize("blank", list(BLANKS))
@pytest.mark.parametrize("field", ["id", "name"])
def test_a_blank_provider_id_or_name_is_refused(cs, field, blank):
    doc = good_doc()
    next(p for p in doc["providers"] if p["id"] == "groq")[field] = BLANKS[blank]
    assert cs.free_ai_problems(doc)


def test_an_accepted_list_always_leaves_a_free_model(cs, tmp_path, monkeypatch):
    """The good list, loaded: the course's own free models are still candidates."""
    check(cs, tmp_path, monkeypatch, good_doc())
    assert cs.free_model_candidates(cs.DEFAULT_MODEL_PREFERENCE)


# --- the withdrawn and EU lists name whole models (d-11df3c): a short entry such as "h-free" matched every model
# ending in "flash-free" as a part of its name, so the setup tested no free model at all
@pytest.mark.parametrize("field", ["opencode_free_withdrawn", "opencode_free_eu_unavailable"])
@pytest.mark.parametrize("stem", ["h-free", "flash-free", "v4.1-flash-free"])
def test_a_short_withdrawn_or_eu_entry_blocks_only_that_exact_model(cs, tmp_path, monkeypatch, field, stem):
    doc = good_doc()
    doc[field] = list(doc.get(field) or []) + [stem]
    assert not cs.free_ai_problems(doc)
    check(cs, tmp_path, monkeypatch, doc)
    listed = list(cs.DEFAULT_MODEL_PREFERENCE) + ["opencode/" + stem]
    got = cs.free_model_candidates(listed)
    assert "opencode/" + stem not in got
    assert got[:len(cs.DEFAULT_MODEL_PREFERENCE)] == cs.DEFAULT_MODEL_PREFERENCE[:cs.FREE_MODEL_TRIES]
    course = tmp_path / "course"
    course.mkdir()
    for m, keep in ((cs.DEFAULT_MODEL_PREFERENCE[0], True), ("opencode/" + stem, False)):
        (course / "opencode.json").write_text(json.dumps({"model": m}), encoding="utf-8")
        assert (cs.previous_free_model(course, listed) == m) is keep, m


@pytest.mark.parametrize("field", ["opencode_free_withdrawn", "opencode_free_eu_unavailable", "both"])
def test_a_list_whose_withdrawn_or_eu_entries_cover_every_free_model_is_refused(cs, field):
    doc = good_doc()
    every = list(doc["opencode_free"])
    if field == "both":
        doc["opencode_free_withdrawn"] = list(doc["opencode_free_withdrawn"]) + every[:1]
        doc["opencode_free_eu_unavailable"] = list(doc["opencode_free_eu_unavailable"]) + every[1:]
    else:
        doc[field] = list(doc.get(field) or []) + every
    assert cs.free_ai_problems(doc), "a list that leaves no OpenCode free model was accepted"
    doc = good_doc()
    doc["opencode_free_withdrawn"] = list(doc["opencode_free_withdrawn"]) + every[:-1]   # one left: still fine
    assert not cs.free_ai_problems(doc)


# --- OpenRouter's downloaded model list (the first source of the free OpenRouter models)
GOOD_OR = {"id": "a/b:free", "pricing": {"prompt": "0", "completion": "0"}, "supported_parameters": ["tools"],
           "architecture": {"input_modalities": ["text"]}, "context_length": 1000,
           "top_provider": {"max_completion_tokens": 100}}
OR_FIELDS = ["id", "pricing", "supported_parameters", "architecture", "context_length", "top_provider",
             "pricing.prompt", "architecture.input_modalities", "top_provider.max_completion_tokens"]


def valid_or_entries(cs, out):
    assert isinstance(out, dict)
    for k, v in out.items():
        assert isinstance(k, str) and k.endswith(":free")
        cap = v["capabilities"]
        assert cap["tools"] is True and set(cap["input"]) <= {"text", "image"} and cap["output"] == ["text"]
        for n in (v.get("limit") or {}).values():
            assert isinstance(n, int) and not isinstance(n, bool) and n > 0


@pytest.mark.parametrize("shape", list(SHAPES) + ["huge number", "text with image in it"])
@pytest.mark.parametrize("field", OR_FIELDS)
def test_a_damaged_openrouter_model_is_skipped_never_raised(cs, field, shape):
    bad = copy.deepcopy(GOOD_OR)
    value = {"huge number": 10 ** 30, "text with image in it": "no images"}.get(shape, SHAPES.get(shape))
    holder, key = (bad, field) if "." not in field else (bad.setdefault(field.split(".")[0], {}), field.split(".")[1])
    if not isinstance(holder, dict):
        holder = bad[field.split(".")[0]] = {}
    put(holder, key, value)
    other = dict(copy.deepcopy(GOOD_OR), id="c/d:free")
    out = cs.openrouter_free_entries([bad, other])          # must not raise
    valid_or_entries(cs, out)
    assert "c/d:free" in out                                # one damaged model never hides the others
    if field == "architecture.input_modalities" and shape == "text with image in it":
        assert out.get("a/b:free", {}).get("capabilities", {}).get("input", ["text"]) == ["text"]


@pytest.mark.parametrize("shape", ["not a document"] + [s for s in SHAPES if SHAPES[s] is not MISSING])
def test_a_damaged_openrouter_download_gives_no_models_never_raised(cs, monkeypatch, shape):
    body = "x" if shape == "not a document" else json.dumps(SHAPES[shape])
    for doc_body in (body, json.dumps({"data": SHAPES.get(shape)})):
        class R:
            def __init__(self, text): self.text = text.encode()
            def read(self, *a): return self.text
            def __enter__(self): return self
            def __exit__(self, *a): return False
        monkeypatch.setattr("urllib.request.urlopen", lambda *a, _b=doc_body, **k: R(_b))
        valid_or_entries(cs, cs.openrouter_free_models())  # must not raise


# --- the Codespace start page's status files (written by the add-on and by the setup)
@pytest.fixture(scope="module")
def sp(tmp_path_factory, cs_module):
    import os
    import sys
    tmp = tmp_path_factory.mktemp("startpage")
    mp = pytest.MonkeyPatch()
    for k, v in dict(MS_FREE_AI_STATE=str(tmp / "state.json"), MS_FREE_AI_FALLBACK=str(tmp / "fallback.json"),
                     MS_SETUP_MARK=str(tmp / "setup-running"), HOME=str(tmp), USERPROFILE=str(tmp)).items():
        mp.setenv(k, v)
    spec = importlib.util.spec_from_file_location("startpage_shapes", ROOT / ".devcontainer" / "startpage" / "server.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    mod.cs.KEY_DIR = tmp / "keys"
    yield mod
    mp.undo()


def status_of(sp, state, fallback):
    for path, value in ((sp.STATE, state), (sp.FALLBACK, fallback)):
        if value is MISSING:
            path.unlink(missing_ok=True)
        else:
            path.write_text(value if isinstance(value, str) and value == "not json{" else json.dumps(value),
                            encoding="utf-8")
    s = sp.ai_status()                                       # must not raise
    json.dumps(s)
    assert isinstance(s["limited"], bool) and isinstance(s["until"], str)
    assert all(isinstance(b, str) and b and "<" not in b for b in s["backups"])
    return s


STATE_SHAPES = dict(SHAPES, **{"not json": "not json{", "huge number": 10 ** 30, "far future": 10 ** 15 * 99})


@pytest.mark.parametrize("shape", list(STATE_SHAPES))
@pytest.mark.parametrize("where", ["state file", "limitedUntil", "lastEvent", "addon", "fallback file",
                                   "a backup's name", "a backup entry"])
def test_a_damaged_start_page_status_file_never_raises(sp, where, shape):
    v = STATE_SHAPES[shape]
    state, fallback = {"limitedUntil": 0, "lastEvent": "", "addon": {"ok": True}}, [{"name": "Groq"}]
    if where == "state file":
        state = v
    elif where == "fallback file":
        fallback = v
    elif where == "a backup's name":
        put(fallback[0], "name", v)
    elif where == "a backup entry":
        fallback = [v] if v is not MISSING else []
    else:
        put(state, where, v)
    status_of(sp, state, fallback)


def test_a_backup_name_is_escaped_for_the_page(sp):
    s = status_of(sp, {}, [{"name": "<img src=x onerror=alert(1)>"}])
    assert s["backups"] == ["&lt;img src=x onerror=alert(1)&gt;"]


# --- d-a1ee8d: the student is sent to a provider's key page only on that provider's own host; a provider name (shown
# in messages and on the start page) is plain text; OpenRouter's key-exchange reply is used only when it is a key
@pytest.mark.parametrize("url", ["https://console.groq.com.evil.example/keys", "https://evil.example/keys",
                                 "https://user@console.groq.com/keys", "https://console.groq.com:8443/keys",
                                 "http://console.groq.com/keys", "https://[broken/keys"])
def test_a_key_page_off_the_providers_own_host_is_refused(cs, url):
    doc = good_doc()
    next(p for p in doc["providers"] if p["id"] == "groq")["key_page"] = url
    assert cs.free_ai_problems(doc), url


def test_the_shipped_key_pages_are_accepted(cs):
    assert not cs.free_ai_problems(good_doc())


@pytest.mark.parametrize("name", ["Groq {x}", "Groq }", "<b>Groq</b>", "Groq\x1b[31m", "Groq\nnext"])
def test_a_provider_name_that_is_not_plain_text_is_refused(cs, name):
    doc = good_doc()
    next(p for p in doc["providers"] if p["id"] == "groq")["name"] = name
    assert cs.free_ai_problems(doc), repr(name)


EXCHANGE_REPLIES = {"key": ({"key": "sk-or-v1-abc"}, "sk-or-v1-abc"), "no key": ({}, ""), "null key": ({"key": None}, ""),
                    "number key": ({"key": 5}, ""), "list key": ({"key": ["a"]}, ""), "object key": ({"key": {"a": 1}}, ""),
                    "key with a line break": ({"key": "sk-or\nx"}, ""), "key with spaces": ({"key": "sk or"}, ""),
                    "list reply": (["sk-or"], ""), "text reply": ("sk-or", ""), "null reply": (None, "")}


@pytest.mark.parametrize("reply", list(EXCHANGE_REPLIES))
def test_openrouter_exchange_returns_a_key_only_when_the_reply_holds_one(cs, monkeypatch, reply):
    import io
    import urllib.request
    body, want = EXCHANGE_REPLIES[reply]
    monkeypatch.setattr(urllib.request, "urlopen", lambda req, timeout=None: io.BytesIO(json.dumps(body).encode()))
    assert cs.openrouter_exchange("code", "verifier") == want
