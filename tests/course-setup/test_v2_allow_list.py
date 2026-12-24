"""Proof with the real OpenCode that a provider the course never offers cannot be used in the course folder (d-5ac597).

The money guard (test_v2_money_guard.py) switches off OpenCode's own providers for the services the course offers
(GUARDED_PROVIDERS). Any OTHER provider OpenCode knows (Anthropic, OpenAI, DeepSeek, ...) would still show its paid models
when the student has a key for it: in an environment variable (OPENAI_API_KEY), an OpenCode sign-in (auth.json) or their
own settings. The course settings therefore name the providers OpenCode may use at all ("enabled_providers": OpenCode's
own free models and our "<id>-free" providers; cs.provider_lists).

Checked with a fake service on this computer (tests/free-ai-switch/mock_provider.py logs every request), fake keys and
a throw-away home folder, so nothing reaches a real service:
  control (the provider's own settings, no course settings): OpenCode lists the provider's models, and naming one sends
  it to the fake service (the leak detector works);
  course folder (cs.provider_lists on the settings write_config writes): naming the same model never reaches the fake
  service, and the provider is not in the list once OpenCode has finished it (tests/course-setup/settled_list.py; the
  unfinished list of the first seconds can show it, d-5f4b02 and d-9f6e57);
  the course's own providers still work there: OpenCode's free models are listed, and a free model of ours
  ("openrouter-free") reaches the fake service with the key.
Needs an OpenCode 2 binary (as test_v2_money_guard.py); OpenCode 1.19+ is checked when tmp/ holds one.
  python -m pytest tests/course-setup/test_v2_allow_list.py -s
"""
from __future__ import annotations

import json
import pathlib
import shutil
import sys
import tempfile

import pytest

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from settled_list import settled_models  # noqa: E402
from test_v2_money_guard import BIN, FREE, cs, env_for, fake, folder, run  # noqa: E402,F401  (fake: the fixture)

pytestmark = pytest.mark.skipif(2 not in BIN, reason="no OpenCode 2 binary")

# providers the course never offers, each with the key variable OpenCode's catalogue reads (models.dev "env")
OTHER = {"openai": "OPENAI_API_KEY", "anthropic": "ANTHROPIC_API_KEY", "deepseek": "DEEPSEEK_API_KEY"}


def course_cfg(url: str, ref: str, major: int) -> dict:
    """What write_config writes with a saved OpenRouter key, for OpenCode `major`, the addresses moved to the fake."""
    guard = cs.money_guard(ref, FREE)
    cfg: dict = {"provider": {"openrouter": guard.pop("provider")["openrouter"]}, **guard}
    cfg["provider"]["openrouter"]["options"]["baseURL"] = f"{url}/or/v1"
    cfg["providers"][cs.OPENROUTER_FREE_ID]["settings"]["baseURL"] = f"{url}/orfree/v1"
    cs.provider_lists(cfg, major)
    return cfg


def course_ready(models: list[str]) -> bool:
    return (any(m.startswith("opencode/") for m in models)
            and any(m.startswith(cs.OPENROUTER_FREE_ID + "/") for m in models))


def setup_home(h0: pathlib.Path, name: str, pid: str, source: str, url: str) -> tuple[pathlib.Path, dict, dict]:
    hs = h0 / name
    hs.mkdir(parents=True, exist_ok=True)
    extra = {OTHER[pid]: f"{pid}-test-not-a-real-key"} if source == "env" else {}
    if source == "signin":
        a = hs / ".local" / "share" / "opencode"
        a.mkdir(parents=True, exist_ok=True)
        (a / "auth.json").write_text(json.dumps({pid: {"type": "api", "key": f"{pid}-test-signin"}}))
    opts = {"apiKey": f"{pid}-test-settings"} if source == "settings" else {}
    return hs, extra, {"options": {**opts, "baseURL": f"{url}/{pid}/v1"}}


@pytest.mark.parametrize("source", ["env", "signin", "settings"])
@pytest.mark.parametrize("pid", list(OTHER))
def test_a_provider_the_course_never_offers_is_not_usable(fake, pid, source):
    h0, url, requests = fake
    hs, extra, own = setup_home(h0, f"allow-{pid}-{source}", pid, source, url)
    key = hs / "openrouter.key"
    key.write_text("sk-or-v1-test-not-a-real-key", encoding="utf-8")
    ref = "{file:" + key.as_posix() + "}"
    control = folder(hs, "control", {"provider": {pid: own}})
    cfg = course_cfg(url, ref, 2)
    # the student's own settings for that provider (a key, or only the address) stay in the course file: the course
    # settings must hold even then (the address points at the fake service, so a leak is seen)
    cfg.setdefault("provider", {})[pid] = own
    course = folder(hs, "course", cfg)

    def control_models() -> list[str]:
        got = settled_models(BIN[2], control, env_for(hs, control, extra), lambda ms: any(m.startswith(pid + "/") for m in ms))
        return [m for m in got if m.startswith(pid + "/")]
    models = control_models()
    assert models, f"{pid}/{source}: the control lists no {pid} model (the test would prove nothing)"
    model = models[0]
    before = len(requests())
    run(BIN[2], control, hs, ["run", "--standalone", "-m", model, cs.PONG_PROMPT], extra)
    sent = [r for r in requests()[before:] if r["path"].startswith(f"/{pid}/")]
    assert sent, f"{pid}/{source}: the key never reached OpenCode in the control, so a refusal would prove nothing"
    leaks = 0
    for _ in range(2):
        assert control_models(), f"{pid}/{source}: the catalogue never loaded; a refusal would prove nothing"
        before = len(requests())
        out = run(BIN[2], course, hs, ["run", "--standalone", "-m", model, cs.PONG_PROMPT], extra)
        leaks += len([r for r in requests()[before:] if r["path"].startswith(f"/{pid}/")])
    # complete = OpenCode's own free models and our provider are both there; [] = it never was
    shown = settled_models(BIN[2], course, env_for(hs, course, extra), course_ready)
    assert shown, f"{pid}/{source}: the course folder's model list was never complete (nothing to judge)"
    listed = len([m for m in shown if m.startswith(pid + "/")])
    print(f"\n  {pid}/{source}: control sent {len(sent)}; course folder sent {leaks}, listed {listed} "
          f"({(out.strip().splitlines() or [''])[-1][:80]})")
    assert leaks == 0, f"{pid}/{source}: a request for {model} reached the service from the course folder"
    assert listed == 0, f"{pid}/{source}: the course folder lists {pid} models"


def test_the_course_providers_still_work_with_the_allow_list(fake):
    h0, url, requests = fake
    hs = h0 / "allow-ours"
    hs.mkdir(parents=True, exist_ok=True)
    key = hs / "openrouter.key"
    key.write_text("sk-or-v1-test-not-a-real-key", encoding="utf-8")
    course = folder(hs, "course", course_cfg(url, "{file:" + key.as_posix() + "}", 2))
    shown = settled_models(BIN[2], course, env_for(hs, course), course_ready)
    zen = [m for m in shown if m.startswith("opencode/") and m.endswith("-free")]
    ours = [m for m in shown if m.startswith(cs.OPENROUTER_FREE_ID + "/")]
    before = len(requests())
    run(BIN[2], course, hs, ["run", "--standalone", "-m", f"{cs.OPENROUTER_FREE_ID}/{sorted(FREE)[0]}", cs.PONG_PROMPT])
    sent = [r for r in requests()[before:] if r["path"].startswith("/orfree/")]
    print(f"\n  allow list: {len(zen)} OpenCode free models, {len(ours)} of ours listed; free model sent {len(sent)}")
    assert zen, "OpenCode's own free models are not listed in the course folder"
    assert sorted(m.split("/", 1)[1] for m in ours) == sorted(FREE)
    assert sent and all(r["model"] == sorted(FREE)[0] for r in sent)


@pytest.mark.skipif(1 not in BIN, reason="no OpenCode 1.x binary in tmp/")
@pytest.mark.parametrize("pid", ["openai", "groq"])
def test_opencode_1_lists_no_provider_outside_the_allow_list(fake, pid):
    """OpenCode 1.19+: a key from the environment for a provider with no course key (openai; groq, whose 1.x whitelist
    is written only with a saved key, d-d55c21) shows none of its models; OpenRouter's free models still show."""
    _h0, url, _requests = fake
    h1 = pathlib.Path(tempfile.mkdtemp(prefix="ms-v1allow-"))
    key = h1 / "openrouter.key"
    key.write_text("sk-or-v1-test-not-a-real-key", encoding="utf-8")
    cfg = course_cfg(url, "{file:" + key.as_posix() + "}", 1)
    env_var = {"openai": "OPENAI_API_KEY", "groq": "GROQ_API_KEY"}[pid]
    course = folder(h1, "course", cfg)
    control = folder(h1, "control", {})
    try:
        ctl, got, ors = [], [], []
        for _ in range(3):
            ctl = ctl or [m for m in run(BIN[1], control, h1, ["models"], {env_var: "x-test"}).split() if m.startswith(pid + "/")]
            out = run(BIN[1], course, h1, ["models"], {env_var: "x-test"}).split()
            got += [m for m in out if m.startswith(pid + "/")]
            ors = ors or [m for m in out if m.startswith("openrouter/")]
    finally:
        shutil.rmtree(h1, ignore_errors=True)
    print(f"\n  OpenCode 1.x, {env_var}: control lists {len(ctl)}, course folder {len(got)}; OpenRouter {len(ors)}")
    assert ctl, f"control: OpenCode 1.x lists no {pid} model from {env_var} (the test would prove nothing)"
    assert not got, got[:3]
    assert ors and all(m.endswith(":free") for m in ors), ors[:3]
