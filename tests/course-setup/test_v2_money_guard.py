"""Proof with the real OpenCode 2 that the course settings leave only OpenRouter's FREE models selectable.

OpenCode 2 ignores the 1.x "whitelist" that hid the paid models. lib/course_setup.money_guard switches off OpenCode's own
"openrouter" provider and adds a provider of ours that lists only the free models. Checked here, with a fake key in a
throw-away home folder (no stored sign-ins; the fake key is refused by OpenRouter, so nothing can be spent):
  control (key, no guard): OpenCode lists paid OpenRouter models, and naming one reaches OpenRouter (auth error);
  guarded: no paid model is listed, every listed OpenRouter model is free, naming a paid one is refused by OpenCode
  itself ("Model unavailable") before anything is sent, and a free one reaches OpenRouter with the key;
  OpenCode 1.x (when its binary is there): the same settings still show only the whitelisted free models.

Needs the OpenCode binaries in the project's gitignored tmp/ (tmp/**/opencode.exe or tmp/**/opencode; v2 required,
1.x optional) and the internet; skips without a v2 binary.
  python -m pytest tests/course-setup/test_v2_money_guard.py -s
"""
from __future__ import annotations

import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "lib"))
import course_setup as cs  # noqa: E402

ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")


def binaries() -> dict[int, pathlib.Path]:
    found: dict[int, pathlib.Path] = {}
    for p in sorted((ROOT / "tmp").glob("**/opencode.exe" if os.name == "nt" else "**/opencode")):
        try:
            out = subprocess.run([str(p), "--version"], capture_output=True, text=True, timeout=60).stdout
        except (OSError, subprocess.SubprocessError):
            continue
        m = re.search(r"(\d+)\.\d+", out)
        if m:
            found.setdefault(int(m.group(1)), p)
    return found


BIN = binaries() if (ROOT / "tmp").is_dir() else {}
if os.environ.get("MS_TEST_OPENCODE"):   # the canary names the exact version to check (tests/opencode-canary.py)
    BIN[2] = pathlib.Path(os.environ["MS_TEST_OPENCODE"])
pytestmark = pytest.mark.skipif(2 not in BIN, reason="no OpenCode 2 binary in tmp/")


@pytest.fixture(scope="module")
def home():
    h = pathlib.Path(tempfile.mkdtemp(prefix="ms-v2guard-"))
    key = h / "openrouter.key"
    key.write_text("sk-or-v1-test-not-a-real-key", encoding="utf-8")
    yield h, "{file:" + key.as_posix() + "}"
    shutil.rmtree(h, ignore_errors=True)


def run(binary: pathlib.Path, folder: pathlib.Path, h: pathlib.Path, args: list[str]) -> str:
    env = {k: v for k, v in os.environ.items() if not k.endswith("_API_KEY")}
    env.update(HOME=str(h), USERPROFILE=str(h), XDG_CONFIG_HOME=str(h / ".config"), XDG_DATA_HOME=str(h / ".local/share"),
               XDG_CACHE_HOME=str(h / ".cache"), XDG_STATE_HOME=str(h / ".local/state"), PWD=str(folder))
    p = subprocess.run([str(binary), *args], cwd=folder, env=env, capture_output=True, text=True, encoding="utf-8",
                       errors="replace", timeout=180, stdin=subprocess.DEVNULL)
    return ANSI.sub("", p.stdout + p.stderr)


def folder(h: pathlib.Path, name: str, cfg: dict) -> pathlib.Path:
    d = h / name
    d.mkdir(exist_ok=True)
    (d / "opencode.json").write_text(json.dumps(cfg), encoding="utf-8")
    return d


@pytest.fixture(scope="module")
def setup(home):
    h, ref = home
    free = cs.openrouter_free_models()
    assert free, "OpenRouter's public model list could not be read (internet?)"
    control = folder(h, "control", {"provider": {"openrouter": {"options": {"apiKey": ref}}}})
    guarded = folder(h, "guarded", cs.money_guard(ref, free))
    paid: list[str] = []
    for _ in range(8):   # a fresh home fetches OpenCode's catalogue first; one slow fetch lists no OpenRouter (seen once)
        listed = run(BIN[2], control, h, ["models", "--standalone"]).split()
        paid = [m for m in listed if m.startswith("openrouter/") and not m.endswith(":free")]
        if paid:
            break
    assert paid, "control: OpenCode lists no paid OpenRouter model with the key (the test would prove nothing)"
    return h, free, control, guarded, paid


def test_guarded_listing_has_only_free_openrouter_models(setup):
    h, free, _control, guarded, _paid = setup
    for _ in range(8):   # OpenCode 2 lists our own provider on only some listings in a fresh home (0,0,0,10,10,0,10,0; 2026-11-30)
        listed = run(BIN[2], guarded, h, ["models", "--standalone"]).split()
        ours = [m for m in listed if m.startswith(cs.OPENROUTER_FREE_ID + "/")]
        if ours:
            break
    print(f"\n  guarded: {len(ours)} OpenRouter models listed, all free; built-in openrouter models listed: "
          f"{sum(m.startswith('openrouter/') for m in listed)}")
    assert not [m for m in listed if m.startswith("openrouter/")]
    assert sorted(m.split("/", 1)[1] for m in ours) == sorted(free)
    assert all(m.endswith(":free") for m in ours)


def test_paid_model_named_with_m_is_refused(setup):
    h, _free, control, guarded, paid = setup
    said_control = run(BIN[2], control, h, ["run", "--standalone", "-m", paid[0], cs.PONG_PROMPT])
    said_guarded = run(BIN[2], guarded, h, ["run", "--standalone", "-m", paid[0], cs.PONG_PROMPT])
    print(f"\n  {paid[0]}\n    control: {said_control.strip().splitlines()[-1]}\n    guarded: {said_guarded.strip().splitlines()[-1]}")
    assert "user not found" in said_control.lower()        # control: the request reached OpenRouter
    assert "model unavailable" in said_guarded.lower()      # guarded: OpenCode refuses before sending
    assert "user not found" not in said_guarded.lower()


def test_free_model_reaches_openrouter_with_the_key(setup):
    h, free, _control, guarded, _paid = setup
    said = run(BIN[2], guarded, h, ["run", "--standalone", "-m", f"{cs.OPENROUTER_FREE_ID}/{sorted(free)[0]}", cs.PONG_PROMPT])
    print(f"\n  free model through our provider: {said.strip().splitlines()[-1]}")
    assert "user not found" in said.lower()   # the fake key arrived at OpenRouter ("no cookie auth" = no key sent)


@pytest.mark.skipif(1 not in BIN, reason="no OpenCode 1.x binary in tmp/")
def test_opencode_1_reads_the_same_settings(setup):
    _h, free, _control, guarded, _paid = setup
    h1 = pathlib.Path(tempfile.mkdtemp(prefix="ms-v1guard-"))   # its own home: OpenCode 2 had used the other one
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
    assert {m.split("/", 1)[1] for m in ors} <= set(free)
