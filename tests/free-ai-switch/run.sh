#!/usr/bin/env bash
# Tests the free-AI switch (course-kit/.opencode/plugins/free-ai-switch.js) against a real OpenCode 2 server and fake
# AI providers (mock_provider.py). No real AI service is called and the user's own OpenCode data is not touched.
#   bash tests/free-ai-switch/run.sh [path-to-opencode]
#   MS_TEST_PLUGIN=<file>  test another copy of the add-on (e.g. the OpenCode 1 version: it must fail here)
#   MS_TEST_NO_PLUGIN=1    control run without the add-on: must fail
#   Ends "ALL PASS" (exit 0), FAIL lines (exit 1), or "INCONCLUSIVE" (exit 2): only TIMEOUT cases, too busy to judge
# Cases:
#   1. free models refuse -> the message is answered by the backup, and the chat shows the automatic note
#   2. while the refusal holds, a NEW message goes straight to the backup (no request to the free models),
#      in the same chat and in a new chat
#   3. no backup connected -> the add-on records why (control: nothing switched, no more requests to the free models)
#   4. the backup is out of free requests -> the next backup in the list answers
#   4b. the backup was withdrawn since the setup tested it (refused by its server; no longer in OpenCode's list) -> the
#      next backup answers
#   5. once the wait is over, a chat that was moved goes back to the built-in free models
#   6. an OpenRouter entry (provider "openrouter-free", as the setup writes for OpenCode 2) is used only if it ends in
#      ":free": a listed model without it is skipped (alone: nothing is switched), the ":free" one answers
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
OC="${1:-opencode}"
# a path is made absolute: the server starts from the course folder, where a relative path names nothing, and every case
# then read as "too slow" (INCONCLUSIVE) instead of a wrong path (2026-12-08)
case "$OC" in */*) [ -f "$OC" ] && OC="$(cd "$(dirname "$OC")" && pwd)/$(basename "$OC")" ;; esac
command -v "$OC" > /dev/null 2>&1 || [ -x "$OC" ] || { echo "FAIL no OpenCode at $OC"; exit 1; }
PY="$(command -v python3 || command -v python)"
PLUGIN="${MS_TEST_PLUGIN:-$ROOT/course-kit/.opencode/plugins/free-ai-switch.js}"
FREE_MODEL="deepseek-v4.1-flash-free" # must exist in OpenCode 2's own list of models (opencode/...)
PORT=18555; OCPORT=18556
stop_pid() { # on Windows (Git Bash) a plain kill can leave the OpenCode server running: stop it by its Windows id
  [ -n "${1:-}" ] || return 0; local win; win="$(cat "/proc/$1/winpid" 2>/dev/null)"; kill "$1" 2>/dev/null
  [ -n "$win" ] && command -v taskkill >/dev/null 2>&1 && taskkill //F //T //PID "$win" >/dev/null 2>&1
  wait "$1" 2>/dev/null; return 0; }
# on Windows outside the home folder: OpenCode looks for other AI tools' skills folders in every folder above the
# course too, and the usual temporary folder is inside the home folder (2026-12-24, d-6969fa)
PUB=""; command -v cygpath >/dev/null 2>&1 && [ -d "${PUBLIC:-}" ] && PUB="$(cygpath -u "$PUBLIC")"
if [ -n "$PUB" ]; then T="$(mktemp -d "$PUB/ms-switch-XXXXXX")"; else T="$(mktemp -d)"; fi
[ -n "$T" ] && [ -d "$T" ] || { echo "FAIL no temporary folder"; exit 1; }
trap 'stop_pid "${SRV:-}"; stop_pid "$MOCK"; sleep 1; rm -rf "$T" 2>/dev/null' EXIT
export XDG_DATA_HOME="$T/xdg/data" XDG_CONFIG_HOME="$T/xdg/config" XDG_STATE_HOME="$T/xdg/state" XDG_CACHE_HOME="$T/xdg/cache"
# and its own empty home folder: OpenCode reads and watches the skills folders there and starts over at every change
mkdir -p "$T/home"; export HOME="$T/home" USERPROFILE="$T/home"
command -v cygpath >/dev/null 2>&1 && USERPROFILE="$(cygpath -w "$T/home")"
export MS_FREE_AI_FALLBACK="$T/fallback.json" MS_FREE_AI_STATE="$T/state.json" OPENCODE_DISABLE_AUTOUPDATE=1
export OPENCODE_PASSWORD="test-$$" # OpenCode 2's server asks every request for this password (user name: opencode)
FAIL=0; SLOW=0
WAIT="${MS_TEST_WAIT:-60}"   # seconds to wait for an answer (tests/free-ai-switch/timeout.sh shortens it)
pass() { echo "PASS $*"; }
# A case in which OpenCode sent no request to any AI provider says nothing about the add-on: the computer was too busy
# (every case failed under load, alone ALL PASS, d-c4d18c). That is a TIMEOUT, not a FAIL; real failures stay FAIL.
fail() { if [ ! -s "$T/requests.log" ]; then echo "TIMEOUT $* (OpenCode sent no request to any AI provider in this case)"; SLOW=1
         else echo "FAIL $*"; FAIL=1; fi; }
fail_hard() { echo "FAIL $*"; FAIL=1; }   # checks that do not depend on speed

"$OC" --version 2>/dev/null | grep -q '^opencode v2\.' || { echo "FAIL this test needs OpenCode 2 ($("$OC" --version 2>&1 | head -1))"; exit 1; }

"$PY" "$HERE/mock_provider.py" $PORT "$T/requests.log" & MOCK=$!
mkdir -p "$T/course/.opencode/plugins"
[ "${MS_TEST_NO_PLUGIN:-}" = 1 ] || cp "$PLUGIN" "$T/course/.opencode/plugins/free-ai-switch.js"
# the course's own config is written in the OpenCode 1 form; OpenCode 2 converts it (provider -> providers, etc.)
cat > "$T/course/opencode.json" <<EOF
{
  "\$schema": "https://opencode.ai/config.json",
  "model": "opencode/$FREE_MODEL",
  "small_model": "opencode/$FREE_MODEL",
  "provider": {
    "opencode": { "options": { "baseURL": "http://127.0.0.1:$PORT/zen/v1", "apiKey": "public" } },
    "backup": { "npm": "@ai-sdk/openai-compatible", "name": "Backup",
      "options": { "baseURL": "http://127.0.0.1:$PORT/backup/v1", "apiKey": "x" },
      "models": { "backup-free": { "name": "Backup Free" } } },
    "tired": { "npm": "@ai-sdk/openai-compatible", "name": "Tired",
      "options": { "baseURL": "http://127.0.0.1:$PORT/tired/v1", "apiKey": "x" },
      "models": { "tired-free": { "name": "Tired Free" } } },
    "gone": { "npm": "@ai-sdk/openai-compatible", "name": "Gone",
      "options": { "baseURL": "http://127.0.0.1:$PORT/gone/v1", "apiKey": "x" },
      "models": { "gone-free": { "name": "Gone Free" } } },
    "openrouter-free": { "npm": "@ai-sdk/openai-compatible", "name": "OpenRouter (free models)",
      "options": { "baseURL": "http://127.0.0.1:$PORT/orfree/v1", "apiKey": "x" },
      "models": { "google/gemma-4-31b-it:free": { "name": "Gemma free" }, "acme/paid-model": { "name": "Paid" } } }
  }
}
EOF
DIR="$T/course"; command -v cygpath >/dev/null 2>&1 && DIR="$(cygpath -m "$DIR")"
api() { # METHOD PATH [json]
  curl -s -m 60 -u "opencode:$OPENCODE_PASSWORD" -X "$1" "$API$2" -H 'Content-Type: application/json' \
    -H "x-opencode-directory: $DIR" ${3:+-d "$3"}
}
SRV=""
start() { # a fresh server (and fresh add-on state) on a new port for each case; "start keep": restart, keep the state
  stop_pid "$SRV"
  OCPORT=$((OCPORT + 1)); API="http://127.0.0.1:$OCPORT"
  while curl -s -m 2 -o /dev/null "$API" 2>/dev/null; do OCPORT=$((OCPORT + 1)); API="http://127.0.0.1:$OCPORT"; done # skip a busy port
  [ "${1:-}" = keep ] || rm -f "$MS_FREE_AI_STATE"; : > "$T/requests.log"
  cd "$T/course"; "$OC" serve --port $OCPORT --hostname 127.0.0.1 --print-logs >> "$T/serve.log" 2>&1 & SRV=$!; cd - >/dev/null
  for _ in $(seq 60); do api GET /api/session 2>/dev/null | grep -q '"data"' && return 0; sleep 1; done
  echo "TIMEOUT the OpenCode server did not start within 60 s"; SLOW=1; return 1
}

ask() { # session-id text [answers] -> waits until the chat holds that many backup answers or 60 s pass
  api POST "/api/session/$1/prompt" "{\"text\":\"$2\"}" >/dev/null
  for _ in $(seq "$WAIT"); do sleep 1; api GET "/api/session/$1/message" > "$T/msgs.json"
    [ "$(grep -o BACKUP-ANSWER "$T/msgs.json" | wc -l)" -ge "${3:-1}" ] && return 0; done
  return 1
}
newsession() { # the first chat of a fresh server can take well over 10 s (OpenCode loads the folder and its add-on)
  local id=""
  for _ in 1 2 3; do
    id="$(api POST /api/session "{\"location\":{\"directory\":\"$DIR\"}}" | "$PY" -c 'import json,sys
try: print(json.load(sys.stdin)["data"]["id"])
except Exception: pass')"
    [ -n "$id" ] && break; sleep 2
  done
  [ -n "$id" ] || echo "FAIL could not create a chat" >&2
  echo "$id"
}

# --- case 3 first (control): no backup listed
echo '[]' > "$MS_FREE_AI_FALLBACK"
start
S="$(newsession)"
ask "$S" "hello" >/dev/null
# wait for the add-on's record instead of a fixed pause (3 s was too short on a busy computer, 2026-11-13)
for _ in $(seq 1 20); do grep -q "no free backup" "$MS_FREE_AI_STATE" 2>/dev/null && break; sleep 1; done
if grep -q "no free backup" "$MS_FREE_AI_STATE" 2>/dev/null && ! grep -q BACKUP-ANSWER "$T/msgs.json"; then
  pass "3 no backup: the refusal was seen, state says no backup connected"
else fail "3 no backup: state=$(cat "$MS_FREE_AI_STATE" 2>/dev/null)"; fi
before=$(grep -c "/zen/" "$T/requests.log"); sleep 15; after=$(grep -c '/zen/' "$T/requests.log")
[ "$after" = "$before" ] && pass "3 no backup: no more requests to the free models after the refusal" || fail "3 still retrying ($before -> $after)"

# --- case 1: refusal -> backup answers, note visible
printf '[{"providerID":"backup","modelID":"backup-free","name":"Backup Free","free":true}]' > "$MS_FREE_AI_FALLBACK"
start
S="$(newsession)"
if ask "$S" "hello"; then pass "1 refusal: the backup answered"; else fail "1 refusal: no backup answer"; fi
grep -q "Automatic note from the course setup" "$T/msgs.json" && pass "1 the chat shows the automatic note" || fail "1 no note in chat"
grep -q '/zen/' "$T/requests.log" && pass "1 control: the free models were really tried first" || fail "1 free models never tried"

# --- case 2: next message goes straight to the backup, in the same chat and in a new one
# Count only requests that carry the second message itself: the first chat's late requests (its title) may still
# reach the free models at any moment, which made a plain count flaky (d-c39084).
if ask "$S" "SECOND-MSG-7Q" 2; then pass "2 new message answered by the backup"; else fail "2 no answer to second message"; fi
S2="$(newsession)"
if ask "$S2" "SECOND-MSG-7Q new chat"; then pass "2 a new chat is answered by the backup"; else fail "2 no answer in a new chat"; fi
zen_second=$(grep '/zen/' "$T/requests.log" | grep -c '"second": true')
backup_second=$(grep '/backup/' "$T/requests.log" | grep -c '"second": true')
[ "$zen_second" = 0 ] && pass "2 the second messages never went to the used-up free models" || fail "2 a second message went to the free models ($zen_second requests)"
[ "$backup_second" -ge 2 ] && pass "2 control: both second messages are visible in the backup's requests" || fail "2 control: the marker was seen $backup_second times (2 expected), so the count above proves nothing"

# --- case 4: first backup out of requests -> next backup
printf '[{"providerID":"tired","modelID":"tired-free","name":"Tired Free","free":true},{"providerID":"backup","modelID":"backup-free","name":"Backup Free","free":true}]' > "$MS_FREE_AI_FALLBACK"
start
S="$(newsession)"
if ask "$S" "hello"; then pass "4 the second backup answered"; else fail "4 no answer"; fi
grep -q '/tired/' "$T/requests.log" && pass "4 control: the first backup was really tried" || fail "4 first backup never tried"

# --- case 4b: first backup withdrawn -> next backup. "vanished": OpenCode itself no longer lists the model
for CASE in gone/gone-free backup/vanished-free; do
  printf '[{"providerID":"%s","modelID":"%s","name":"Old Free","free":true},{"providerID":"backup","modelID":"backup-free","name":"Backup Free","free":true}]' "${CASE%/*}" "${CASE#*/}" > "$MS_FREE_AI_FALLBACK"
  start
  S="$(newsession)"
  if ask "$S" "hello"; then pass "4b $CASE withdrawn: the next backup answered"; else fail "4b $CASE withdrawn: no answer (state=$(cat "$MS_FREE_AI_STATE" 2>/dev/null | head -c 400))"; fi
  [ "$CASE" = gone/gone-free ] && { grep -q '/gone/' "$T/requests.log" && pass "4b control: the withdrawn backup was really tried" || fail "4b the withdrawn backup was never tried"; }
done

# --- case 5: after the wait (shortened to 20 s here; 3 hours for students) the chat goes back to the free models,
# also when OpenCode was restarted in between (a chat keeps its model across restarts, so the add-on must remember it)
printf '[{"providerID":"backup","modelID":"backup-free","name":"Backup Free","free":true}]' > "$MS_FREE_AI_FALLBACK"
export MS_FREE_AI_RECHECK_MS=20000
start
S="$(newsession)"
ask "$S" "hello" && moved5=1 || moved5=0 # the chat must really have moved to the backup first, else "went back" proves nothing
start keep
sleep 20
ask "$S" "THIRD-MSG-5R" 2 && pass "5 the third message was answered" || fail "5 no answer to the third message"
[ "$moved5" = 1 ] && grep '/zen/' "$T/requests.log" | grep -q '"third": true' && pass "5 after the wait and a restart the chat went back to the built-in free models"   || fail "5 after the wait the chat did not go back (moved to the backup first: $moved5)"
unset MS_FREE_AI_RECHECK_MS

# --- case 6: OpenRouter entries need ":free", also under the provider name "openrouter-free"
printf '[{"providerID":"openrouter-free","modelID":"acme/paid-model","name":"Paid","free":true}]' > "$MS_FREE_AI_FALLBACK"
start
S="$(newsession)"
ask "$S" "hello" >/dev/null
for _ in $(seq 1 20); do grep -q "no free backup" "$MS_FREE_AI_STATE" 2>/dev/null && break; sleep 1; done
if grep -q "no free backup" "$MS_FREE_AI_STATE" 2>/dev/null && ! grep -q '/orfree/' "$T/requests.log"; then
  pass "6 an openrouter-free model without :free is never used"
else fail "6 an openrouter-free model without :free was used or the refusal not seen (state=$(cat "$MS_FREE_AI_STATE" 2>/dev/null))"; fi
printf '[{"providerID":"openrouter-free","modelID":"acme/paid-model","name":"Paid","free":true},{"providerID":"openrouter-free","modelID":"google/gemma-4-31b-it:free","name":"OpenRouter: google/gemma-4-31b-it:free","free":true}]' > "$MS_FREE_AI_FALLBACK"
start
S="$(newsession)"
if ask "$S" "hello"; then pass "6 the openrouter-free :free model answered"; else fail "6 no answer from the openrouter-free :free model"; fi
grep '/orfree/' "$T/requests.log" | grep -q '"model": "google/gemma-4-31b-it:free"' && pass "6 control: the request really went to openrouter-free's :free model" || fail "6 openrouter-free :free model never reached"
grep '/orfree/' "$T/requests.log" | grep -q 'acme/paid-model' && fail "6 the model without :free was sent a request" || pass "6 the model without :free was skipped"

# the add-on loaded without an error (OpenCode 2 logs a plugin that fails to load)
if grep -i 'free-ai-switch' "$T/serve.log" | grep -qi 'level=\(error\|warn\)'; then
  fail_hard "the add-on logged an error: $(grep -i 'free-ai-switch' "$T/serve.log" | grep -i 'level=\(error\|warn\)' | head -1 | cut -c1-300)"
else pass "the add-on loaded without an error or warning"; fi
# the add-on's own record of its start (the start page shows a failure): this OpenCode started it
"$PY" -c 'import json,sys; a=json.load(open(sys.argv[1])).get("addon") or {}; sys.exit(0 if a.get("ok") is True else 1)' "$MS_FREE_AI_STATE" 2>/dev/null \
  && pass "the add-on recorded that it started (state.addon.ok)" || fail "no started record: $(cat "$MS_FREE_AI_STATE" 2>/dev/null | head -c 300)"

# no skills folder of this computer was read: they change while other programs work, and OpenCode starts over each time
seen="$(grep -o 'path="[^"]*[\\/]skills"' "$T/serve.log" | grep -v "$(basename "$T")" | sort -u | head -3)"
if ! grep -q "$(basename "$T")" "$T/serve.log"; then fail_hard "the server log names no folder of this test, so the skills check proves nothing"
elif [ -n "$seen" ]; then fail_hard "OpenCode read skills folders outside the test: $seen"
else pass "OpenCode read no skills folder outside the test"; fi

# a paid-looking entry is never used: an OpenRouter model without :free must be ignored by the add-on
grep -q 'endsWith(":free")' "$PLUGIN" && grep -q '\^openrouter' "$PLUGIN" && pass "guard: OpenRouter entries must end in :free" || fail_hard "guard missing"

if [ "$FAIL" = 0 ] && [ "$SLOW" = 1 ]; then
  echo "INCONCLUSIVE: no FAIL, but OpenCode was too slow to judge the TIMEOUT cases; run it again when the computer is quieter"
  exit 2
fi
[ "$FAIL" = 0 ] && echo "ALL PASS" || { echo "--- state"; cat "$MS_FREE_AI_STATE" 2>/dev/null; echo "--- requests"; cat "$T/requests.log"; echo "--- serve log (errors)"; grep -i 'level=\(error\|warn\)' "$T/serve.log" | cut -c1-400 | tail -15; }
exit $FAIL
