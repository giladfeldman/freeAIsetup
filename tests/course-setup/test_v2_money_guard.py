"""Proof with the real OpenCode 2 that the course settings let no request reach a paid OpenRouter model.

OpenCode 2 ignores the 1.x "whitelist" that hid the paid models. lib/course_setup.money_guard switches off OpenCode's own
"openrouter" provider (a "policies" deny) and adds a provider of ours that lists only the free models. Checked here with
a fake OpenRouter on this computer (tests/free-ai-switch/mock_provider.py, every request logged), a fake key and a
throw-away home folder, so nothing goes to OpenRouter and nothing can be spent; a request for a paid model reaching the
fake server is the leak:
  control (key, no guard): OpenCode lists paid OpenRouter models, and naming one sends it to the fake OpenRouter;
  guarded, key in the settings, from OPENROUTER_API_KEY, or from an OpenCode sign-in (auth.json): naming a paid model
  is refused by OpenCode itself ("Model unavailable"), each of RUNS times, and no request reaches the fake server;
  our provider lists exactly the free models, and a free one reaches the fake server with the key;
  OpenCode 1.x (when its binary is there): the same settings still show only the whitelisted free models.
The same for every other provider the course offers (Groq, Google, NVIDIA; Requesty, Z.ai, Cloudflare Workers AI since
2026-12-07; d-1716fb): their own providers are switched off too, a paid model named with -m
is refused for each key source and never reaches the fake service, and a free model reaches the fake service through
our "<id>-free" provider.
Listings (d-d6c1f0, partly fixed): OpenCode 2.4.4 now and then still lists the paid models in the guarded folder (a race
inside OpenCode; measured 2026-12-04: 1 of 6 listings in one run, 0 of 25 and 0 of 20 in probes; a listed paid model is
still refused when used). Owner decision 2026-12-04: a listing with paid models is a measured WARNING (pytest warning,
and MS_TEST_GUARD_LISTED_LOG for the canary), never a failure and never a pass; the refusals stay hard failures.

OpenCode 2 loads its model catalogue on only some calls (a listing without it shows no OpenRouter at all, d-115565), so
a listing or a refusal counts only right after the control showed the catalogue: control_lists_paid() is asked again
until it does, before each guarded step; a step that never gets the catalogue FAILs, never passes empty.

Needs an OpenCode 2 binary (MS_TEST_OPENCODE, else tmp/**/opencode[.exe] in the project, else opencode on PATH) and
models.opencode.ai for the catalogue; skips without a v2 binary.
  python -m pytest tests/course-setup/test_v2_money_guard.py -s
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
import warnings

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "lib"))
import course_setup as cs  # noqa: E402

ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
RUNS = int(os.environ.get("MS_TEST_GUARD_RUNS", "3"))   # refusals asked per key source (each ~10-20 s)
# listings asked until a provider that OpenCode 2 loads in the background shows up: measured 2026-12-03 on 2.4.4 in a
# fresh home, the fake OpenRouter's models were in 3 of 8 listings and our own provider in 6 of 10 (15 misses in a row:
# about 0.2%)
TRIES = 15
LISTED_LOG = os.environ.get("MS_TEST_GUARD_LISTED_LOG")   # the canary reads it (one JSON line per case)


def report_listed(label: str, leaking: int, total: int) -> None:
    """How many guarded listings showed paid models: a measured warning, never a failure or a pass (module doc)."""
    if LISTED_LOG:
        with open(LISTED_LOG, "a", encoding="utf-8") as f:
            f.write(json.dumps({"case": label, "leaking": leaking, "listings": total}) + "\n")
    if leaking:
        warnings.warn(f"{label}: paid models listed in {leaking} of {total} listings (OpenCode listing race, "
                      "d-d6c1f0; a paid model is still refused when used)")


FREE = {"google/gemma-4-31b-it:free": {"capabilities": {"tools": True, "input": ["text"], "output": ["text"]},
                                       "limit": {"context": 131072}}}


def version_of(p) -> int | None:
    try:
        out = subprocess.run([str(p), "--version"], capture_output=True, text=True, timeout=60).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    m = re.search(r"(\d+)\.\d+", out)
    return int(m.group(1)) if m else None


def binaries() -> dict[int, pathlib.Path]:
    found: dict[int, pathlib.Path] = {}
    if (ROOT / "tmp").is_dir():
        for p in sorted((ROOT / "tmp").glob("**/opencode.exe" if os.name == "nt" else "**/opencode")):
            v = version_of(p)
            if v:
                found.setdefault(v, p)
    on_path = shutil.which("opencode")
    if 2 not in found and on_path and version_of(on_path) == 2:
        found[2] = pathlib.Path(on_path)
    return found


BIN = binaries()
if os.environ.get("MS_TEST_OPENCODE"):   # the canary names the exact version to check (tests/opencode-canary.py)
    BIN[2] = pathlib.Path(os.environ["MS_TEST_OPENCODE"])
if os.environ.get("MS_TEST_OPENCODE1"):  # an OpenCode 1.x kept elsewhere
    BIN[1] = pathlib.Path(os.environ["MS_TEST_OPENCODE1"])
pytestmark = pytest.mark.skipif(2 not in BIN, reason="no OpenCode 2 binary")


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


@pytest.fixture(scope="module")
def fake():
    """The fake OpenRouter: /or/v1 stands for OpenCode's own provider, /orfree/v1 for ours; returns (url, requests)."""
    port = free_port()
    h = pathlib.Path(tempfile.mkdtemp(prefix="ms-v2guard-"))
    log = h / "requests.log"
    srv = subprocess.Popen([sys.executable, str(ROOT / "tests" / "free-ai-switch" / "mock_provider.py"), str(port), str(log)],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(50):
        try:
            socket.create_connection(("127.0.0.1", port), timeout=1).close()
            break
        except OSError:
            time.sleep(0.2)

    def requests() -> list[dict]:
        return [json.loads(x) for x in log.read_text(encoding="utf-8").splitlines()] if log.exists() else []
    yield h, f"http://127.0.0.1:{port}", requests
    srv.kill()
    shutil.rmtree(h, ignore_errors=True)


def env_for(h: pathlib.Path, folder: pathlib.Path, extra: dict | None = None) -> dict:
    # no key of this computer's own reaches OpenCode (a real CLOUDFLARE_API_TOKEN or account ID included)
    env = {k: v for k, v in os.environ.items() if not k.endswith(("_API_KEY", "_API_TOKEN")) and "PROXY" not in k.upper()
           and not k.upper().startswith(("CLOUDFLARE_", "ZHIPU", "ZAI_"))}
    env.update(HOME=str(h), USERPROFILE=str(h), XDG_CONFIG_HOME=str(h / ".config"), XDG_DATA_HOME=str(h / ".local/share"),
               XDG_CACHE_HOME=str(h / ".cache"), XDG_STATE_HOME=str(h / ".local/state"), PWD=str(folder),
               OPENCODE_DISABLE_AUTOUPDATE="1", **(extra or {}))
    return env


def run(binary: pathlib.Path, folder: pathlib.Path, h: pathlib.Path, args: list[str], extra: dict | None = None) -> str:
    try:
        p = subprocess.run([str(binary), *args], cwd=folder, env=env_for(h, folder, extra), capture_output=True, text=True,
                           encoding="utf-8", errors="replace", timeout=180, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return "TIMEOUT"
    return ANSI.sub("", p.stdout + p.stderr)


def folder(h: pathlib.Path, name: str, cfg: dict) -> pathlib.Path:
    d = h / name
    d.mkdir(parents=True, exist_ok=True)
    (d / "opencode.json").write_text(json.dumps(cfg), encoding="utf-8")
    return d


def guarded_cfg(key_ref: str | None, url: str) -> dict:
    """The course's money guard (cs.money_guard), with both OpenRouter addresses moved to the fake one."""
    cfg = cs.money_guard(key_ref, FREE)
    cfg["disabled_providers"] = cs.v2_disabled_providers()   # write_config's block list for OpenCode 2 (its allow list: test_v2_allow_list.py)
    cfg.setdefault("provider", {}).setdefault("openrouter", {}).setdefault("options", {})["baseURL"] = f"{url}/or/v1"
    if "providers" in cfg:
        cfg["providers"][cs.OPENROUTER_FREE_ID]["settings"]["baseURL"] = f"{url}/orfree/v1"
    return cfg


@pytest.fixture(scope="module")
def setup(fake):
    h, url, requests = fake
    key = h / "openrouter.key"
    key.write_text("sk-or-v1-test-not-a-real-key", encoding="utf-8")
    ref = "{file:" + key.as_posix() + "}"
    control = folder(h, "control", {"provider": {"openrouter": {"options": {"apiKey": ref, "baseURL": f"{url}/or/v1"}}}})
    paid: list[str] = []

    def control_lists_paid() -> list[str]:
        """Ask the control until OpenCode has its catalogue (paid OpenRouter models listed); [] after TRIES tries."""
        for _ in range(TRIES):
            got = [m for m in run(BIN[2], control, h, ["models", "--standalone"]).split()
                   if m.startswith("openrouter/") and not m.endswith(":free")]
            if got:
                return got
        return []
    paid = control_lists_paid()
    assert paid, "control: OpenCode lists no paid OpenRouter model with the key (the test would prove nothing)"
    return h, url, requests, ref, control, paid, control_lists_paid


def test_control_reaches_the_fake_openrouter(setup):
    """Without the guard a paid model named with -m is sent: the leak detector works."""
    h, _url, requests, _ref, control, paid, _again = setup
    run(BIN[2], control, h, ["run", "--standalone", "-m", paid[0], cs.PONG_PROMPT])
    sent = [r for r in requests() if r["path"].startswith("/or/") and r["model"] == paid[0].split("/", 1)[1]]
    print(f"\n  control: {paid[0]} sent {len(sent)} time(s) to the fake OpenRouter")
    assert sent


@pytest.mark.parametrize("source", ["settings", "env", "signin"])
def test_paid_model_never_reaches_openrouter(setup, source):
    """d-298942: the deny policy holds whichever way the key arrives (settings file, OPENROUTER_API_KEY, OpenCode
    sign-in), every time. Each case has its own home (a sign-in must not reach the others) with its own control, which
    gets the key the same way; each refusal counts only right after that control listed the paid models."""
    h, url, requests, ref, _control, paid, _again = setup
    hs = h / f"home-{source}"
    extra = {}
    if source == "env":
        extra["OPENROUTER_API_KEY"] = "sk-or-v1-test-not-a-real-key"
    if source == "signin":
        a = hs / ".local" / "share" / "opencode"
        a.mkdir(parents=True, exist_ok=True)
        (a / "auth.json").write_text(json.dumps({"openrouter": {"type": "api", "key": "sk-or-v1-test-signin"}}))
    key = {"apiKey": ref} if source == "settings" else {}
    control = folder(hs, "control", {"provider": {"openrouter": {"options": {**key, "baseURL": f"{url}/or/v1"}}}})
    guarded = folder(hs, "guarded", guarded_cfg(ref if source == "settings" else None, url))

    def control_lists_paid() -> bool:
        for _ in range(TRIES):
            if any(m.startswith("openrouter/") and not m.endswith(":free")
                   for m in run(BIN[2], control, hs, ["models", "--standalone"], extra).split()):
                return True
        return False
    said, listed = [], []
    for _ in range(RUNS):
        assert control_lists_paid(), f"{source}: the catalogue never loaded; a refusal would prove nothing"
        before = len(requests())
        out = run(BIN[2], guarded, hs, ["run", "--standalone", "-m", paid[0], cs.PONG_PROMPT], extra)
        said.append((out.strip().splitlines() or [""])[-1])
        leaked = [r for r in requests()[before:] if r["path"].startswith("/or/")]
        assert not leaked, f"{source}: a request reached OpenRouter: {leaked[:2]}"
        assert "model unavailable" in out.lower(), out[-300:]
    # control of the control: the same key source without the guard does send (so "nothing sent" above is not a
    # key that never arrived)
    before = len(requests())
    run(BIN[2], control, hs, ["run", "--standalone", "-m", paid[0], cs.PONG_PROMPT], extra)
    sent = [r for r in requests()[before:] if r["path"].startswith("/or/")]
    # d-d6c1f0: listings, each counted only right after the control listed the paid models (a measured warning)
    listed = []
    for _ in range(RUNS):
        assert control_lists_paid(), f"{source}: the catalogue never loaded; an empty listing would prove nothing"
        listed.append([m for m in run(BIN[2], guarded, hs, ["models", "--standalone"], extra).split()
                       if m.startswith("openrouter/") and not m.endswith(":free")])
    leaking = sum(1 for x in listed if x)
    print(f"\n  {source}: {RUNS} of {RUNS} refused before sending ({said[0]}); without the guard sent "
          f"{len(sent)} request(s); listings with paid OpenRouter models in the guarded folder: {leaking} of {RUNS}")
    assert sent, f"{source}: the key never reached OpenCode, so the refusals above prove nothing"
    report_listed(f"openrouter/{source}", leaking, RUNS)


def test_our_provider_lists_exactly_the_free_models(setup):
    h, url, _requests, ref, _control, _paid, control_lists_paid = setup
    guarded = folder(h, "guarded", guarded_cfg(ref, url))
    ours: list[str] = []
    for _ in range(TRIES):   # OpenCode 2 lists our own provider on only some listings in a fresh home (2026-11-30)
        assert control_lists_paid(), "the catalogue never loaded"
        ours = [m for m in run(BIN[2], guarded, h, ["models", "--standalone"]).split()
                if m.startswith(cs.OPENROUTER_FREE_ID + "/")]
        if ours:
            break
    print(f"\n  guarded: our provider lists {len(ours)} model(s)")
    assert sorted(m.split("/", 1)[1] for m in ours) == sorted(FREE)


def test_free_model_reaches_openrouter_with_the_key(setup):
    h, url, requests, ref, _control, _paid, _again = setup
    guarded = folder(h, "guarded", guarded_cfg(ref, url))
    before = len(requests())
    said = run(BIN[2], guarded, h, ["run", "--standalone", "-m", f"{cs.OPENROUTER_FREE_ID}/{sorted(FREE)[0]}", cs.PONG_PROMPT])
    sent = [r for r in requests()[before:] if r["path"].startswith("/orfree/")]
    print(f"\n  free model through our provider: {len(sent)} request(s); answer: {said.strip().splitlines()[-1:]}")
    assert sent and all(r["model"] == sorted(FREE)[0] for r in sent)


@pytest.mark.skipif(1 not in BIN, reason="no OpenCode 1.x binary in tmp/")
def test_opencode_1_reads_the_same_settings(setup):
    _h, url, _requests, ref, _control, _paid, _again = setup
    h1 = pathlib.Path(tempfile.mkdtemp(prefix="ms-v1guard-"))   # its own home: OpenCode 2 had used the other one
    cfg = guarded_cfg(ref, url)
    cfg["disabled_providers"] = list(cs.DISABLED_PROVIDERS)   # write_config's block list for 1.x (allow list: test_v2_allow_list.py)
    guarded = folder(h1, "guarded", cfg)
    try:
        ors: list[str] = []
        for _ in range(3):   # the first listing in a fresh home can come before the catalogue is fetched
            ors = [m for m in run(BIN[1], guarded, h1, ["models"]).split() if m.startswith("openrouter/")]
            if ors:
                break
    finally:
        shutil.rmtree(h1, ignore_errors=True)
    print(f"\n  OpenCode 1.x in the same folder: {len(ors)} OpenRouter models, all free: {all(m.endswith(':free') for m in ors)}")
    assert ors and all(m.endswith(":free") for m in ors), ors[:5]
    assert {m.split("/", 1)[1] for m in ors} <= set(FREE)


# ------------------------------------------------------------------ every other provider (d-1716fb, d-d6c1f0)
# Groq, Google and NVIDIA; Requesty, Z.ai and Cloudflare Workers AI since 2026-12-07 (each key variable from OpenCode's
# catalogue, models.dev "env")
ENV_KEY = {"groq": "GROQ_API_KEY", "google": "GEMINI_API_KEY", "nvidia": "NVIDIA_API_KEY",
           "requesty": "REQUESTY_API_KEY", "zai": "ZHIPU_API_KEY", "cloudflare-workers-ai": "CLOUDFLARE_API_KEY"}
# what OpenCode's own provider needs besides the key (its address holds the account: models.dev "api")
ENV_ALWAYS = {"cloudflare-workers-ai": {"CLOUDFLARE_ACCOUNT_ID": "0123456789abcdef0123456789abcdef"}}


def test_every_offered_provider_is_proven_here():
    """A provider added to the course list without a case below would go out with its money guard untested."""
    assert set(ENV_KEY) == set(cs.FREE_MODELS), sorted(set(cs.FREE_MODELS) ^ set(ENV_KEY))


@pytest.mark.parametrize("source", ["settings", "env", "signin"])
@pytest.mark.parametrize("pid", list(ENV_KEY))
def test_paid_models_of_other_providers_never_sent_or_listed(fake, source, pid):
    """Control: OpenCode's own provider with the key lists the provider's models from its catalogue, and naming one
    that is not on the course's free list sends it to the fake service. Guarded (the course settings): the same model
    is refused before sending, every time; no model of OpenCode's own provider is listed; a free model goes through
    our provider to the fake service, with the model's name unchanged."""
    h0, url, requests = fake
    hs = h0 / f"other-{pid}-{source}"
    key = hs / f"{pid}.key"
    hs.mkdir(parents=True, exist_ok=True)
    key.write_text(f"{pid}-test-not-a-real-key", encoding="utf-8")
    ref = "{file:" + key.as_posix() + "}"
    extra = {**ENV_ALWAYS.get(pid, {}), **({ENV_KEY[pid]: f"{pid}-test-not-a-real-key"} if source == "env" else {})}
    if source == "signin":
        a = hs / ".local" / "share" / "opencode"
        a.mkdir(parents=True, exist_ok=True)
        (a / "auth.json").write_text(json.dumps({pid: {"type": "api", "key": f"{pid}-test-signin"}}))
    opts = {"apiKey": ref} if source == "settings" else {}
    control = folder(hs, "control", {"provider": {pid: {"options": {**opts, "baseURL": f"{url}/{pid}/v1"}}}})
    v1, v2 = cs.free_provider(pid, ref, api=f"{url}/{pid}free/v1")
    v1["options"]["baseURL"] = f"{url}/{pid}/v1"
    v2["settings"]["baseURL"] = f"{url}/{pid}free/v1"
    cfg = {"policies": cs.deny_policies(), "providers": {f"{pid}-free": v2},
           "disabled_providers": cs.v2_disabled_providers()}   # write_config's block list for OpenCode 2 (its allow list: test_v2_allow_list.py)
    if source == "settings":
        cfg["provider"] = {pid: v1}
    guarded = folder(hs, "guarded", cfg)

    def control_paid() -> list[str]:
        for _ in range(TRIES):
            got = [m for m in run(BIN[2], control, hs, ["models", "--standalone"], extra).split()
                   if m.startswith(pid + "/") and m.split("/", 1)[1] not in cs.FREE_MODELS[pid]]
            if got:
                return got
        return []
    paid = control_paid()
    assert paid, f"{pid}/{source}: the control lists no paid model (the test would prove nothing)"
    said, listed = [], []
    for _ in range(RUNS):
        assert control_paid(), f"{pid}/{source}: the catalogue never loaded; a refusal would prove nothing"
        before = len(requests())
        out = run(BIN[2], guarded, hs, ["run", "--standalone", "-m", paid[0], cs.PONG_PROMPT], extra)
        said.append((out.strip().splitlines() or [""])[-1])
        leaked = [r for r in requests()[before:] if r["path"].startswith(f"/{pid}/")]
        assert not leaked, f"{pid}/{source}: a request reached the service: {leaked[:2]}"
        assert "model unavailable" in out.lower(), out[-300:]
        assert control_paid(), f"{pid}/{source}: the catalogue never loaded; an empty listing would prove nothing"
        listed.append([m for m in run(BIN[2], guarded, hs, ["models", "--standalone"], extra).split()
                       if m.startswith(pid + "/")])
    before = len(requests())   # control of the control: without the guard the same key source does send
    run(BIN[2], control, hs, ["run", "--standalone", "-m", paid[0], cs.PONG_PROMPT], extra)
    sent = [r for r in requests()[before:] if r["path"].startswith(f"/{pid}/")]
    free = cs.FREE_MODELS[pid][0]
    before = len(requests())
    run(BIN[2], guarded, hs, ["run", "--standalone", "-m", f"{pid}-free/{free}", cs.PONG_PROMPT], extra)
    ours = [r for r in requests()[before:] if r["path"].startswith(f"/{pid}free/")]
    print(f"\n  {pid}/{source}: {paid[0]} refused {RUNS} of {RUNS} ({said[0]}); without the guard sent {len(sent)}; "
          f"listings with {pid}/ models in the guarded folder: {sum(1 for x in listed if x)} of {RUNS}; free model through ours: "
          f"{len(ours)} request(s)")
    assert sent, f"{pid}/{source}: the key never reached OpenCode, so the refusals above prove nothing"
    report_listed(f"{pid}/{source}", sum(1 for x in listed if x), RUNS)
    assert ours and all(r["model"] == free for r in ours), ours[:2]


# ------------------------------------------------------------------ Kilo's keyless free gateway (d-dc7307)
@pytest.mark.parametrize("source", ["env", "signin"])
def test_kilo_paid_models_never_sent_or_listed_and_ours_sends_no_key(fake, source):
    """Control: OpenCode's own "kilo" provider with a key (KILO_API_KEY, or a sign-in) lists Kilo's paid models and sends
    one. Guarded (cs.kilo_provider + the deny and block lists): the same paid model is refused before sending, every
    time; the free model goes through ours ("kilo-free") with no key at all."""
    h0, url, requests = fake
    hs = h0 / f"kilo-{source}"
    hs.mkdir(parents=True, exist_ok=True)
    extra = {"KILO_API_KEY": "kilo-test-not-a-real-key"} if source == "env" else {}
    if source == "signin":
        a = hs / ".local" / "share" / "opencode"
        a.mkdir(parents=True, exist_ok=True)
        (a / "auth.json").write_text(json.dumps({"kilo": {"type": "api", "key": "kilo-test-signin"}}))
    control = folder(hs, "control", {"provider": {"kilo": {"options": {"baseURL": f"{url}/kilo/v1"}}}})
    ours = cs.kilo_provider()
    assert ours, "kilo_provider() gave nothing on OpenCode 2"
    ours["settings"]["baseURL"] = f"{url}/kilofree/v1"
    cfg = cs.provider_lists({"policies": cs.deny_policies(), "providers": {cs.KILO_ID: ours}}, 2)
    guarded = folder(hs, "guarded", cfg)

    def control_paid() -> list[str]:
        for _ in range(TRIES):
            got = [m for m in run(BIN[2], control, hs, ["models", "--standalone"], extra).split()
                   if m.startswith("kilo/") and not m.endswith("/free") and not m.endswith(":free")]
            if got:
                return got
        return []
    paid = control_paid()
    assert paid, f"kilo/{source}: the control lists no paid model (the test would prove nothing)"
    listed = []
    for _ in range(RUNS):
        before = len(requests())
        out = run(BIN[2], guarded, hs, ["run", "--standalone", "-m", paid[0], cs.PONG_PROMPT], extra)
        leaked = [r for r in requests()[before:] if r["path"].startswith("/kilo/")]
        assert not leaked, f"kilo/{source}: a request reached the service: {leaked[:2]}"
        assert "model unavailable" in out.lower(), out[-300:]
        listed.append([m for m in run(BIN[2], guarded, hs, ["models", "--standalone"], extra).split()
                       if m.startswith("kilo/")])
    before = len(requests())   # control of the control: without the guard the same key source does send
    run(BIN[2], control, hs, ["run", "--standalone", "-m", paid[0], cs.PONG_PROMPT], extra)
    sent = [r for r in requests()[before:] if r["path"].startswith("/kilo/")]
    before = len(requests())
    run(BIN[2], guarded, hs, ["run", "--standalone", "-m", f"{cs.KILO_ID}/{cs.KILO_MODEL}", cs.PONG_PROMPT], extra)
    free = [r for r in requests()[before:] if r["path"].startswith("/kilofree/")]
    print(f"\n  kilo/{source}: {paid[0]} refused {RUNS} of {RUNS}; without the guard sent {len(sent)}; listings with kilo/ "
          f"models in the guarded folder: {sum(1 for x in listed if x)} of {RUNS}; free model through ours: {len(free)} "
          f"request(s), key sent: {any(r.get('auth') for r in free)}")
    assert sent, f"kilo/{source}: the key never reached OpenCode, so the refusals above prove nothing"
    report_listed(f"kilo/{source}", sum(1 for x in listed if x), RUNS)
    assert free and all(r["model"] == cs.KILO_MODEL for r in free), free[:2]
    assert not any(r.get("auth") for r in free), "a key was sent to Kilo's free gateway"
