#!/bin/bash
# Gatekeeper's verdict on a download the Mac setup installs (d-b24363): a REJECTED file is never installed, an accepted
# one is, and an answer that says nothing about the file (no spctl, an error) does not stop the install. Offline:
# spctl, curl and installer are stand-ins. The real verdicts come from tests/mac-real.sh on GitHub's Macs.
#   bash tests/gatekeeper.sh [<folder with setup-mac.sh>]   (another folder = the old code)
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1"; fi; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
sed -n '/^gatekeeper_note() {/,/^cran_r() {/p' "$ROOT/setup-mac.sh" | sed '$d' > "$W/gk.sh"
case_run() { # $1 = spctl exit code, $2 = spctl answer ("" = no spctl at all)
  ( LOG_FILE="$W/log.txt"; : > "$LOG_FILE"; : > "$W/installed"; SUDO=""
    say() { echo "$*" >> "$W/said.txt"; }; retry() { "$@"; }; run() { "$@"; }
    curl() { local o; while [ $# -gt 0 ]; do [ "$1" = -o ] && o="$2"; shift; done; echo pkg > "$o"; }
    installer() { echo installed > "$W/installed"; }
    if [ -n "$2" ]; then spctl() { echo "$SP_OUT"; return "$SP_RC"; }; else spctl() { echo "spctl: command not found" >&2; return 127; }; fi
    SP_RC="$1"; SP_OUT="$2"; : > "$W/said.txt"
    . "$W/gk.sh"
    mac_pkg "https://example.org/R-4.6.2-x86_64.pkg"; echo "rc=$?" > "$W/rc" )
}
case_run 3 "/tmp/R-4.6.2-x86_64.pkg: rejected"
check "a rejected package is not installed" '[ ! -s "$W/installed" ]'
check "a rejected package fails the step" 'grep -q "rc=1" "$W/rc"'
check "the student is told Gatekeeper rejected it" 'grep -q "rejected R-4.6.2-x86_64.pkg" "$W/said.txt"'
check "the verdict is in the log" 'grep -q "Gatekeeper check (install) of .*exit 3: .*rejected" "$W/log.txt"'
case_run 0 "/tmp/R-4.6.2-x86_64.pkg: accepted source=Notarized Developer ID"
check "an accepted package is installed" 'grep -q installed "$W/installed"'
check "an accepted package passes" 'grep -q "rc=0" "$W/rc"'
check "an accepted package says nothing to the student" '[ ! -s "$W/said.txt" ]'
case_run 1 "spctl: an internal error"
check "an error from spctl does not stop the install" 'grep -q installed "$W/installed"'
case_run 127 ""
check "no spctl at all does not stop the install" 'grep -q installed "$W/installed"'
# every downloaded app or installer the setup runs goes through the check, and a refusal stops that install
check "RStudio is copied only when Gatekeeper did not reject it" 'grep -q "if gatekeeper_note \"\$t/mnt/RStudio.app\" execute; then" "$ROOT/setup-mac.sh"'
check "VS Code (Intel) is copied only after the check" 'grep -q "&& gatekeeper_note \"\$t/x/Visual Studio Code.app\" execute \\\\" "$ROOT/setup-mac.sh"'
check "R and Quarto packages go through mac_pkg (checked)" '[ "$(grep -c "mac_pkg \"" "$ROOT/setup-mac.sh")" -ge 2 ] && ! grep -n "installer -pkg" "$ROOT/setup-mac.sh" | grep -v "gatekeeper_note" | grep -q .'
echo "gatekeeper.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
