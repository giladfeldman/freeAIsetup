"""Release tool for the freeAIsetup pack.

  uv run --with cryptography python tools/release.py keygen
      Creates the signing key (once) OUTSIDE the repo and outside Dropbox:
      %USERPROFILE%\\.freeaisetup\\release-key.pem (keep a backup copy, e.g. on a USB stick).
      Writes the matching public keys into update/pubkey.xml (Windows) and update/pubkey.pem (Mac/Linux).

  uv run --with cryptography python tools/release.py manifest --version 2026.11.8.1 --notes "..."
      Writes VERSION, release/manifest.json (SHA-256 of every pack file) and release/manifest.sig.
      Then commit, tag v<version>, and push the tag (see docs/releasing.md).

  uv run --with cryptography python tools/release.py verify
      Checks release/manifest.sig against update/pubkey.pem, every listed file's SHA-256, that every pack
      file is listed, and that VERSION matches. Exit 1 on any mismatch. Run it on the release commit.

The installed pack refuses any update whose manifest signature does not match update/pubkey.*,
so even someone who takes over the GitHub account cannot push code to students.
"""
from __future__ import annotations

import argparse
import base64
import datetime as dt
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PACK = ["install-windows.cmd", "setup-windows.ps1", "setup-mac.sh", "VERSION", "lib", "course-kit", "doctor", "guide", "update"]
SKIP = ("__pycache__", ".pyc", ".bak", ".DS_Store")
VERSION_OK = re.compile(r"\d+(\.\d+){1,3}")   # it becomes a tag, a folder name and part of an address
PRIVATE = re.compile(r"(^\.env($|\.)|\.(pem|key|pfx|p12)$|~$|\.sw[op]$)", re.I)   # update/pubkey.pem is the one exception
KEY = pathlib.Path(os.environ.get("FREEAISETUP_KEY", pathlib.Path.home() / ".freeaisetup" / "release-key.pem"))


def pack_files() -> list[pathlib.Path]:
    out = []
    for k in PACK:
        p = ROOT / k
        for f in ([p] if p.is_file() else sorted(p.rglob("*"))):
            if f.is_file() and not any(s in f.as_posix() for s in SKIP):
                out.append(f)
    # what is listed is published and installed on every student's computer: a private file, a link, or a file that is
    # not in git (left lying in the folder) stops the release
    rel = {f.relative_to(ROOT).as_posix(): f for f in out}
    bad = [f"{r} (looks private)" for r, f in rel.items() if PRIVATE.search(f.name) and r != "update/pubkey.pem"]
    bad += [f"{r} (a link)" for r, f in rel.items() if f.is_symlink()]
    if (ROOT / ".git").exists():
        # VERSION is written by this tool, so it may be changed, but it is in git
        got = subprocess.run(["git", "-C", str(ROOT), "ls-files", "-z"], capture_output=True, check=True).stdout.decode("utf-8")
        tracked = set(got.split("\0"))
        bad += [f"{r} (not in git)" for r in rel if r not in tracked]
    if bad:
        sys.exit("FAIL these files must not go into a release: " + ", ".join(bad))
    return out


def keygen() -> None:
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    if KEY.exists():
        sys.exit(f"{KEY} already exists; refusing to overwrite the signing key")
    KEY.parent.mkdir(parents=True, exist_ok=True)
    k = rsa.generate_private_key(public_exponent=65537, key_size=3072)
    fd = os.open(KEY, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)   # readable by this account only, from the first byte
    with os.fdopen(fd, "wb") as f:
        f.write(k.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                serialization.NoEncryption()))
    write_public(k.public_key())
    print(f"signing key written to {KEY}  -- keep a backup copy; never commit it")


def write_public(pub) -> None:
    from cryptography.hazmat.primitives import serialization
    nums = pub.public_numbers()
    b = lambda n: base64.b64encode(n.to_bytes((n.bit_length() + 7) // 8, "big")).decode()
    (ROOT / "update").mkdir(exist_ok=True)
    (ROOT / "update" / "pubkey.xml").write_text(
        f"<RSAKeyValue><Modulus>{b(nums.n)}</Modulus><Exponent>{b(nums.e)}</Exponent></RSAKeyValue>\n", encoding="ascii")
    (ROOT / "update" / "pubkey.pem").write_bytes(
        pub.public_bytes(serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo))


def manifest(version: str, notes: str, key: pathlib.Path = KEY, out_dir: pathlib.Path | None = None) -> pathlib.Path:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding
    if not VERSION_OK.fullmatch(version):
        sys.exit(f"FAIL {version!r} is not a version like 2026.12.22.1")
    priv = serialization.load_pem_private_key(key.read_bytes(), password=None)
    pack_files()   # a refused release changes nothing: refuse before VERSION is written
    (ROOT / "VERSION").write_text(version + "\n", encoding="ascii", newline="\n")
    files = {f.relative_to(ROOT).as_posix(): hashlib.sha256(f.read_bytes()).hexdigest() for f in pack_files()}
    doc = {"version": version, "published": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
           "notes": notes, "files": dict(sorted(files.items()))}
    data = (json.dumps(doc, indent=1, ensure_ascii=False) + "\n").encode("utf-8")
    sig = priv.sign(data, padding.PKCS1v15(), hashes.SHA256())
    out = out_dir or (ROOT / "release")
    out.mkdir(parents=True, exist_ok=True)
    (out / "manifest.json").write_bytes(data)
    (out / "manifest.sig").write_text(base64.b64encode(sig).decode() + "\n", encoding="ascii", newline="\n")
    print(f"release {version}: {len(files)} files signed -> {out / 'manifest.json'}")
    return out


def verify(root: pathlib.Path = ROOT) -> int:
    """0 if the signed manifest matches the files on disk, else 1 (prints what differs)."""
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding
    data = (root / "release" / "manifest.json").read_bytes()
    sig = base64.b64decode((root / "release" / "manifest.sig").read_text())
    pub = serialization.load_pem_public_key((root / "update" / "pubkey.pem").read_bytes())
    # Windows checks updates with pubkey.xml, Mac and Linux with pubkey.pem: they must be the same key
    xml = (root / "update" / "pubkey.xml").read_text(encoding="ascii")
    n, e = (int.from_bytes(base64.b64decode(re.search(f"<{t}>([^<]+)</{t}>", xml).group(1)), "big") for t in ("Modulus", "Exponent"))
    if (n, e) != (pub.public_numbers().n, pub.public_numbers().e):
        print("FAIL update/pubkey.xml and update/pubkey.pem hold different keys")
        return 1
    try:
        pub.verify(sig, data, padding.PKCS1v15(), hashes.SHA256())
    except InvalidSignature:
        print("FAIL signature does not match update/pubkey.pem")
        return 1
    doc = json.loads(data)
    bad = [f for f, h in doc["files"].items()
           if not (root / f).is_file() or hashlib.sha256((root / f).read_bytes()).hexdigest() != h]
    unlisted = sorted(set(f.relative_to(root).as_posix() for f in pack_files()) - set(doc["files"])) if root == ROOT else []
    ver = (root / "VERSION").read_text().strip()
    problems = ([f"changed or missing: {', '.join(bad)}"] if bad else []) +         ([f"not in manifest: {', '.join(unlisted)}"] if unlisted else []) +         ([f"VERSION {ver} != manifest {doc['version']}"] if ver != doc["version"] else [])
    print(("FAIL " + "; ".join(problems)) if problems else
          f"PASS signature OK, {len(doc['files'])} files match, version {doc['version']}")
    return 1 if problems else 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("keygen")
    m = sub.add_parser("manifest")
    m.add_argument("--version", required=True)
    m.add_argument("--notes", default="")
    sub.add_parser("verify")
    a = ap.parse_args()
    if a.cmd == "verify":
        sys.exit(verify())
    keygen() if a.cmd == "keygen" else manifest(a.version, a.notes)
