"""Publishing on Vercel's free plan needs a git e-mail that is on the student's GitHub account (d-566ff1).

PolyU Hackathon 2 deploy rehearsal (2026-12-03): "Deployment was blocked: GitHub couldn't verify an account for the
commit". The course rules tell the AI to set git's e-mail to the student's private GitHub address before the first
commit, and the guide gives the same command; it was run in Windows PowerShell 5.1 and in bash (2026-12-10).
"""
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[2]
CMD = """git config --global user.email "$(gh api user --jq '.id')+$(gh api user --jq '.login')@users.noreply.github.com\""""


def test_the_course_rules_set_the_github_noreply_email_before_publishing():
    text = (ROOT / "course-kit" / "AGENTS.md").read_text(encoding="utf-8")
    publishing = text.split("## Publishing", 1)[1]
    assert "users.noreply.github.com" in publishing and "user.email" in publishing
    assert re.search(r"couldn.t verify an account", publishing)


def test_the_guide_gives_the_same_command():
    text = (ROOT / "guide" / "walkthrough.md").read_text(encoding="utf-8")
    part6 = text.split("# Part 6", 1)[1].split("# Part 7", 1)[0]
    assert CMD in part6
    assert CMD in (ROOT / "course-kit" / "AGENTS.md").read_text(encoding="utf-8")
