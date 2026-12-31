"""The skill release file (outside audit 2026-12-27, N2 and N3): what is refused before it is unpacked, and an older copy
with the installer's marker is not taken for this release. Offline."""
import importlib.util
import io
import pathlib
import tarfile

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("course_setup_unpack", ROOT / "lib" / "course_setup.py")
cs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cs)


def tar(path, files):
    with tarfile.open(path, "w:gz") as tf:
        for name, size in files:
            ti = tarfile.TarInfo(name)
            ti.size = size
            tf.addfile(ti, io.BytesIO(b"x" * size))
    return path


OK = [("consult/SKILL.md", 5), ("consult/scripts/consult.py", 5)]


def test_a_plain_release_is_unpacked(tmp_path):
    assert (cs.af_unpack(tar(tmp_path / "a.tgz", OK), tmp_path / "x", "consult") / "scripts" / "consult.py").is_file()


@pytest.mark.parametrize("extra,says", [
    ([("consult/..\\evil.txt", 1)], "unexpected entry"), ([("consult/a\\b.txt", 1)], "unexpected entry"),
    ([("consult/SKILL.md", 9)], "twice"), ([("consult/skill.md", 9)], "twice"), ([("consult/./SKILL.md", 9)], "twice")])
def test_refused_entries(tmp_path, extra, says):
    with pytest.raises(ValueError, match=says):
        cs.af_unpack(tar(tmp_path / "a.tgz", OK + extra), tmp_path / "x", "consult")
    assert not (tmp_path / "x").exists()


def test_a_small_file_that_unpacks_to_too_much_is_refused(tmp_path):
    a = tar(tmp_path / "a.tgz", OK + [("consult/big", cs.SKILL_MAX_UNPACKED)])
    assert a.stat().st_size < 1_000_000   # it passes the limit on the download
    with pytest.raises(ValueError, match="more than a skill holds"):
        cs.af_unpack(a, tmp_path / "x", "consult")
    with pytest.raises(ValueError, match="more than a skill holds"):
        cs.af_unpack(tar(tmp_path / "b.tgz", OK + [(f"consult/{i}", 0) for i in range(cs.SKILL_MAX_FILES)]),
                     tmp_path / "x", "consult")


def test_an_older_copy_with_the_marker_is_not_this_release(tmp_path):
    src = cs.af_unpack(tar(tmp_path / "a.tgz", OK), tmp_path / "x", "consult")
    assert cs.skill_copy_of(cs.CONSULT, src, tmp_path / "home") is None
    d = tmp_path / "home" / ".agents" / "skills" / "consult"
    (d / "scripts").mkdir(parents=True)
    for f in ("SKILL.md", cs.CONSULT.marker, "scripts/consult.py"):
        (d / f).write_text("old", encoding="utf-8")
    assert cs.skill_copy_of(cs.CONSULT, src, tmp_path / "home") is None
    (d / "scripts" / "consult.py").write_bytes((src / "scripts" / "consult.py").read_bytes())
    assert cs.skill_copy_of(cs.CONSULT, src, tmp_path / "home") == d
