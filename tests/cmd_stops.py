"""install-windows.cmd's own stops send the anonymous result too (d-adbed1).

The zip's starter stops before setup-windows.ps1 runs in two places: a computer whose rules forbid scripts (:managed)
and a zip that was not unpacked and could not be found (:inzip_manual). The setup's result message (the daily summary
counts it) was sent by neither. Tested as a class, each stop x (counting on | MS_NO_COUNT=1), against a local stand-in
for the log box (MS_LOG_URL); the student answers "n" to the report question. The policy is a stand-in: a
small powershell.exe first on PATH answers AllSigned to the policy question and passes
everything else to the real PowerShell. Nothing leaves this computer.
  python tests/cmd_stops.py [<folder with install-windows.cmd>]   (another folder = the old code)
"""
from __future__ import annotations

import http.server
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import threading

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[1])
POSTS: list[tuple[str, bytes]] = []
FAILS: list[str] = []
PASSES = 0


def check(name: str, ok: bool, detail: str = "") -> None:
    global PASSES
    print(("PASS " if ok else "FAIL ") + name + (f"  ({detail})" if detail and not ok else ""))
    if ok:
        PASSES += 1
    else:
        FAILS.append(name)


class Box(http.server.BaseHTTPRequestHandler):
    def do_POST(self):  # noqa: N802
        n = int(self.headers.get("content-length") or 0)
        POSTS.append((self.path, self.rfile.read(n)))
        self.send_response(200); self.end_headers(); self.wfile.write(b"stored\n")

    def log_message(self, *a):
        pass


def run(folder: pathlib.Path, env_extra: dict, answer: str = "n\r\n\r\n") -> subprocess.CompletedProcess:
    env = dict(os.environ, MS_LOG_URL=f"http://127.0.0.1:{PORT}", **env_extra)
    env.pop("MS_NO_COUNT", None)
    env.pop("NoDefaultCurrentDirectoryInExePath", None)
    if (folder / "VERSION").exists():   # the managed-computer case: the stand-in policy answer first on PATH
        env["PATH"] = str(tmp / "standin") + os.pathsep + env.get("PATH", "")
    env.update(env_extra)
    return subprocess.run(["cmd", "/c", str(folder / "install-windows.cmd")], cwd=folder, env=env, input=answer,
                          capture_output=True, text=True, timeout=120)


def results() -> list[dict]:
    return [json.loads(b) for p, b in POSTS if p.startswith("/result")]


srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Box)
PORT = srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()
tmp = pathlib.Path(tempfile.mkdtemp(prefix="ms-cmdstops-"))
try:
    # 1. a managed computer: the pack folder, with the stand-in policy answer
    pack = tmp / "student-setup"; pack.mkdir()
    shutil.copy2(ROOT / "install-windows.cmd", pack)
    (pack / "setup-windows.ps1").write_text("Write-Host 'the setup must not run here'; exit 9\n")
    (pack / "VERSION").write_text("2026.12.3.1\n")
    # the stand-in: a small program named powershell.exe (a .cmd would never return to the cmd that calls it)
    real_ps = shutil.which("powershell")
    cs = tmp / "stand-in.cs"
    cs.write_text("""using System; using System.Diagnostics;
public static class P { public static int Main(string[] a) {
  string line = Environment.CommandLine; string rest = line.Substring(line.IndexOf(line.StartsWith("\\"") ? "\\" " : " ") + 1);
  if (rest.Contains("Get-ExecutionPolicy")) { Console.WriteLine("AllSigned"); return 0; }
  var si = new ProcessStartInfo(@"%s", rest); si.UseShellExecute = false;
  var p = Process.Start(si); p.WaitForExit(); return p.ExitCode; } }""" % real_ps)
    standin = tmp / "standin"; standin.mkdir()
    subprocess.run([real_ps, "-NoProfile", "-Command",
                    f"Add-Type -TypeDefinition (Get-Content -Raw -LiteralPath '{cs}') -OutputType ConsoleApplication -OutputAssembly '{standin / 'powershell.exe'}'"],
                   check=True, capture_output=True, timeout=120)
    for count in (True, False):
        POSTS.clear()
        r = run(pack, {} if count else {"MS_NO_COUNT": "1"})
        res = results()
        label = "counting on" if count else "MS_NO_COUNT=1"
        check(f"managed computer ({label}): stops with its message, the setup does not run",
              r.returncode == 3 and "managed by an organisation" in r.stdout and "must not run" not in r.stdout, f"exit {r.returncode} {r.stdout[-300:]}")
        if count:
            ok = (len(res) == 1 and res[0].get("platform") == "windows" and res[0].get("outcome") == "failed"
                  and res[0].get("stage") == "installer" and res[0].get("version") == "2026.12.3.1"
                  and res[0].get("issues") == [["FAIL", "Managed computer", "PowerShell policy AllSigned forbids setup scripts", "installer"]])
            check("managed computer: one anonymous result sent, naming the stop", ok, f"posts {POSTS}")
        else:
            check("managed computer, MS_NO_COUNT=1: no result sent", not res, f"posts {POSTS}")
        check(f"managed computer ({label}): the student said no to the report: no report sent",
              not [p for p, _ in POSTS if p.startswith("/upload")], f"posts {POSTS}")
        body = b" ".join(b for _, b in POSTS).decode("utf-8", "replace")
        check(f"managed computer ({label}): nothing sent names this account",
              os.environ.get("USERNAME", "\0") not in body and str(pathlib.Path.home()) not in body, body[:300])

    # the question itself: Enter or a typed yes sends, another answer or a closed input (no keyboard to answer) does not
    for label, answer, sends in (("Enter", "\r\n\r\n", True), ("yes", "Yes\r\n\r\n", True), ("another word", "later\r\n\r\n", False),
                                 ("closed input", "", False)):
        POSTS.clear()
        r = run(pack, {"MS_NO_COUNT": "1"}, answer)
        sent = [p for p, _ in POSTS if p.startswith("/upload")]
        check(f"managed computer, answer {label}: report {'sent' if sends else 'not sent'}",
              r.returncode == 3 and "Send a short report" in r.stdout and len(sent) == (1 if sends else 0), f"exit {r.returncode} posts {POSTS}")

    # 2. started from inside a zip that cannot be found: only the cmd, in a folder with no zip near it
    lone = tmp / "lone"; lone.mkdir()
    shutil.copy2(ROOT / "install-windows.cmd", lone)
    for count in (True, False):
        POSTS.clear()
        r = run(lone, {} if count else {"MS_NO_COUNT": "1"})
        res = results()
        label = "counting on" if count else "MS_NO_COUNT=1"
        check(f"zip not unpacked ({label}): stops with its message", r.returncode == 2 and "still inside the zip" in r.stdout,
              f"exit {r.returncode} {r.stdout[-300:]}")
        if count:
            check("zip not unpacked: one anonymous result sent, naming the stop",
                  len(res) == 1 and res[0].get("stage") == "installer" and res[0]["issues"][0][:2] == ["FAIL", "Zip not unpacked"],
                  f"posts {POSTS}")
        else:
            check("zip not unpacked, MS_NO_COUNT=1: no result sent", not res, f"posts {POSTS}")
finally:
    srv.shutdown()
    shutil.rmtree(tmp, ignore_errors=True)
print(f"RESULT pass={PASSES} fail={len(FAILS)}")
sys.exit(1 if FAILS else 0)
