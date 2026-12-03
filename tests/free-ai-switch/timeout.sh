#!/usr/bin/env bash
# run.sh on a computer too busy to judge says so (INCONCLUSIVE, exit 2) instead of reporting a broken add-on (d-c4d18c).
# A stand-in OpenCode answers the server's own questions but never sends a request to any AI provider, as a starved
# OpenCode does. Every case must then be a TIMEOUT, none a FAIL. No real OpenCode and no AI service are used.
#   bash tests/free-ai-switch/timeout.sh [run.sh to test]   (another run.sh = the old code)
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
RUN="${1:-$HERE/run.sh}"
PY="$(command -v python3 || command -v python)"
W="$(mktemp -d)"; trap 'rm -rf "$W" 2>/dev/null' EXIT
cat > "$W/fake_server.py" <<'EOF'
import http.server, json, sys
class H(http.server.BaseHTTPRequestHandler):
    def _ok(self):
        n = int(self.headers.get("content-length") or 0); self.rfile.read(n)
        b = json.dumps({"data": {"id": "ses_1"} if self.command == "POST" else []}).encode()
        self.send_response(200); self.send_header("content-type", "application/json"); self.end_headers(); self.wfile.write(b)
    do_GET = do_POST = _ok
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
EOF
cat > "$W/opencode" <<EOF
#!/usr/bin/env bash
case "\$1" in
  --version) echo "opencode v2.4.2" ;;
  serve) shift; while [ \$# -gt 0 ]; do [ "\$1" = --port ] && port="\$2"; shift; done; exec "$PY" "$W/fake_server.py" "\$port" ;;
esac
EOF
chmod +x "$W/opencode"
out="$(MS_TEST_WAIT=3 bash "$RUN" "$W/opencode" 2>&1)"; rc=$?
FAILS=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; FAILS=$((FAILS + 1)); fi; }
check "a starved OpenCode: the run ends INCONCLUSIVE with exit 2 (was: FAIL, exit 1)" '[ "$rc" = 2 ] && echo "$out" | grep -q "^INCONCLUSIVE"'
check "a starved OpenCode: the cases are TIMEOUT lines" '[ "$(echo "$out" | grep -c "^TIMEOUT")" -ge 5 ]'
check "a starved OpenCode: no case is reported as a FAIL of the add-on" '! echo "$out" | grep -q "^FAIL [0-9]"'
[ "$FAILS" = 0 ] && echo "ALL PASS" || { echo "--- run.sh said (exit $rc):"; echo "$out" | grep -E "^(PASS|FAIL|TIMEOUT|INCONCLUSIVE|ALL)" | head -30; exit 1; }
