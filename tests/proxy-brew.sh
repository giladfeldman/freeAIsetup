#!/usr/bin/env bash
# setup-mac.sh, two failures of 2026-11-30 tested as classes (functions lifted, stand-ins for curl/brew, no network):
#  - a proxy that nothing answers: each variable form (HTTPS_PROXY, https_proxy, HTTP_PROXY, http_proxy, with a
#    login) is warned about by name, a proxy that answers is not, and a login never reaches the screen or log;
#  - Homebrew's installer that cannot be downloaded: a clear FAIL naming the site, the download error in the log, and
#    the empty installer is never run.
#   bash tests/proxy-brew.sh [<folder with setup-mac.sh>]   (another folder = the old code)
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1"; fi; }
W="$(mktemp -d)"; trap 'rm -rf "$W"; [ -n "${SRV:-}" ] && kill "$SRV" 2>/dev/null' EXIT
lift() { sed -n "/^$1() {/,/^}/p" "$ROOT/setup-mac.sh"; }
{ lift setup_proxy; sed -n '/^port_open() {/,/fi; }/p' "$ROOT/setup-mac.sh"; lift fetch_text; lift pkg_manager; } > "$W/f.sh"
free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])' 2>/dev/null || python -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])'; }

common() { PLATFORM=linux; LOG_FILE="$W/log"; : > "$LOG_FILE"; : > "$W/rows"
  say() { printf '%s\n' "$*" >> "$W/rows"; }; ok() { echo "OK|$1|$2" >> "$W/rows"; }
  warn() { echo "WARN|$1|$2" >> "$W/rows"; }; fail() { echo "FAIL|$1|$2" >> "$W/rows"; }
  step() { :; }; have() { [ "$1" != brew ] && command -v "$1" >/dev/null 2>&1; }; add_path() { :; }; record_install() { :; }; }

DEAD="$(free_port)"
for form in "HTTPS_PROXY=http://127.0.0.1:$DEAD" "https_proxy=127.0.0.1:$DEAD" "HTTP_PROXY=http://127.0.0.1:$DEAD" \
            "http_proxy=http://127.0.0.1:$DEAD" "HTTPS_PROXY=http://student:s3cret@127.0.0.1:$DEAD"; do
  ( unset HTTPS_PROXY https_proxy HTTP_PROXY http_proxy; common; . "$W/f.sh"; export "$form"; setup_proxy )
  v="${form%%=*}"
  check "dead proxy in $v is warned about by name" 'grep -q "^WARN|Proxy|.*$v.*127.0.0.1:$DEAD.*nothing answers" "$W/rows"'
  check "a proxy login never shows ($v)" '! grep -q "s3cret\|student" "$W/rows" "$W/log"'
done

# a proxy that answers: no warning
python3 -c 'import socket,time; s=socket.socket(); s.bind(("127.0.0.1",0)); s.listen(5); print(s.getsockname()[1], flush=True); time.sleep(30)' > "$W/port" 2>/dev/null &
SRV=$!; for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$W/port" ] && break; sleep 0.3; done
LIVE="$(cat "$W/port")"
( unset HTTPS_PROXY https_proxy HTTP_PROXY http_proxy; common; . "$W/f.sh"; export HTTPS_PROXY="http://127.0.0.1:$LIVE"; setup_proxy )
check "a proxy that answers is not warned about" '[ -n "$LIVE" ] && ! grep -q "^WARN|Proxy" "$W/rows"'

# Homebrew's installer cannot be downloaded
( common; PLATFORM=mac; NO_BREW=0; DRY_RUN=0; . "$W/f.sh"
  curl() { echo "curl: (6) Could not resolve host: raw.githubusercontent.com" >&2; return 6; }
  have() { [ "$1" != brew ] && command -v "$1" >/dev/null 2>&1; }
  pkg_manager ) > "$W/out" 2>&1
check "blocked installer download: a FAIL that names the site" 'grep -q "^FAIL|Homebrew|.*raw.githubusercontent.com" "$W/rows"'
check "blocked installer download: curl's own error is in the log" 'grep -q "Could not resolve host" "$W/log"'

echo "proxy-brew.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
