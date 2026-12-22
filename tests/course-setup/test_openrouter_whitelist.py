"""The OpenRouter free-model list in opencode.json must come out non-empty on a fresh computer.

Runs lib/course_setup.write_config with the real `opencode` on PATH, inside a throw-away home folder that holds no
OpenCode sign-ins (a student's first run, a new Codespace) and a fake OpenRouter key. The model list comes from
OpenCode's catalogue, so the fake key is never sent anywhere.

Origin 2026-11-13: the list was taken in a bare temporary folder, where OpenCode does not know the key, so it found
no OpenRouter models and wrote "whitelist": [], which hides every OpenRouter model ("Provider not found").
Developer machines passed because OpenCode had its own OpenRouter sign-in stored there.

2026-11-29, OpenCode 2: it ignores the whitelist, so the free models now also come through a provider of ours
("openrouter-free", only the free models) and OpenCode's own "openrouter" provider is switched off; both lists must be
non-empty and free-only. (tests/course-setup/test_v2_money_guard.py proves that a paid model is then refused.)

Usage: python tests/course-setup/test_openrouter_whitelist.py   (exit 0 = PASS)
Uses an OpenCode binary in the project's gitignored tmp/ when there is one (the newest), else `opencode` on PATH.
"""
from __future__ import annotations

import json
import os
import pathlib
import shutil
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]


def local_opencode() -> pathlib.Path | None:
    import re
    import subprocess
    best = None
    for p in (ROOT / "tmp").glob("**/opencode.exe" if os.name == "nt" else "**/opencode"):
        try:
            m = re.search(r"(\d+)\.(\d+)", subprocess.run([str(p), "--version"], capture_output=True, text=True,
                                                         timeout=60).stdout)
        except (OSError, subprocess.SubprocessError):
            continue
        if m and (best is None or (int(m[1]), int(m[2])) > best[0]):
            best = ((int(m[1]), int(m[2])), p)
    return best[1] if best else None


def main() -> int:
    local = local_opencode() if (ROOT / "tmp").is_dir() else None
    if local:
        os.environ["PATH"] = str(local.parent) + os.pathsep + os.environ.get("PATH", "")
        print(f"  using {local}")
    if not shutil.which("opencode"):
        print("FAIL opencode not on PATH: this test needs the real OpenCode")
        return 1
    home = pathlib.Path(tempfile.mkdtemp(prefix="ms-orwl-"))
    try:
        for var, sub in (("HOME", ""), ("USERPROFILE", ""), ("XDG_CONFIG_HOME", ".config"),
                         ("XDG_DATA_HOME", ".local/share"), ("XDG_CACHE_HOME", ".cache"),
                         ("XDG_STATE_HOME", ".local/state")):
            os.environ[var] = str(home / sub) if sub else str(home)
        os.environ.pop("OPENROUTER_API_KEY", None)
        sys.path.insert(0, str(ROOT / "lib"))
        sys.modules.pop("course_setup", None)   # a copy imported before HOME was set would keep the real key folder
        import course_setup as cs   # imported after HOME is set: KEY_DIR comes from the home folder

        if not str(cs.KEY_DIR).startswith(str(home)):
            print(f"FAIL key folder is not inside the test home: {cs.KEY_DIR}")
            return 1
        cs.save_key("openrouter", "sk-or-v1-test-not-a-real-key")
        # the default free model is tested elsewhere (test_v2_config.py); here only the OpenRouter lists count
        cs.free_model = lambda log=print, record=None: (cs.DEFAULT_MODEL_PREFERENCE[0], [])
        course = home / "MetaScience"
        target = cs.write_config(course, log=lambda m: print("  log:", m))
        cfg = json.loads(target.read_text(encoding="utf-8"))
        wl = cfg.get("provider", {}).get("openrouter", {}).get("whitelist")
        ours = list(cfg.get("providers", {}).get(cs.OPENROUTER_FREE_ID, {}).get("models", {}))
        checks = [
            ("openrouter is in the settings", "openrouter" in cfg.get("provider", {})),
            ("the free-model list is not empty (OpenCode 1.x whitelist)", bool(wl)),
            ("every listed model is a free one", bool(wl) and all(m.endswith(":free") for m in wl)),
            ("OpenCode's own openrouter provider is switched off (OpenCode 2)",
             {"action": "provider.use", "resource": "openrouter", "effect": "deny"} in cfg.get("policies", [])),
            ("our free-only provider lists free models only (OpenCode 2)", bool(ours) and all(m.endswith(":free") for m in ours)),
        ]
        ours_id = cs.catalog_id("openrouter")
        if cs.oc_major() >= 2:   # one running server, asked until its list is finished (settled_list.py says why)
            sys.path.insert(0, str(ROOT / "tests" / "course-setup"))
            from settled_list import settled_models
            listed = [m for m in settled_models(shutil.which("opencode"), course, dict(os.environ),
                                                lambda ms: any(m.startswith(ours_id + "/") for m in ms))
                      if m.startswith(ours_id + "/")]
        else:
            listed = cs.list_models(ours_id, course)
        checks.append(("OpenCode shows OpenRouter models in the course folder", bool(listed)))
        checks.append(("every OpenRouter model shown there is a free one", bool(listed) and all(m.endswith(":free") for m in listed)))
        bad = 0
        for name, ok in checks:
            print(("PASS " if ok else "FAIL ") + name)
            bad += not ok
        print(f"  whitelist: {len(wl or [])} models; listed in course folder: {len(listed)}")
        print("ALL PASS" if not bad else f"{bad} FAILED")
        return 1 if bad else 0
    finally:
        shutil.rmtree(home, ignore_errors=True)


def test_openrouter_free_lists():   # pytest entry; skips where no OpenCode can be found
    import pytest
    if not ((ROOT / "tmp").is_dir() and local_opencode()) and not shutil.which("opencode"):
        pytest.skip("no OpenCode binary")
    saved = dict(os.environ)
    try:
        assert main() == 0
    finally:
        os.environ.clear()
        os.environ.update(saved)
        sys.modules.pop("course_setup", None)


if __name__ == "__main__":
    sys.exit(main())
