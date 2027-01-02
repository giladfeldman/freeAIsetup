#!/usr/bin/env bash
# QA step 3b on Linux (the Codespace is Linux): the free-AI switch test and the start page test, in the test image
# that tests/run-tests.ps1 builds once (python3 and curl already in it), so nothing is installed on each run (d-a907cb).
#   powershell -ExecutionPolicy Bypass -File tests\run-tests.ps1 -Only switch
# Downloads OpenCode at the setup's pinned minimum (OPENCODE_PIN in setup-mac.sh) and checks it against the setup's
# own checksum before using it. Ends "ALL PASS" or exits 1.
[ -e /etc/metascience-test-image ] || { echo "Refused: this test installs and deletes in the home folder. Run it only in the Docker test image (tests/run-tests.ps1)."; exit 2; }
set -u
SRC="${1:-/src}"
V="$(sed -n 's/^OPENCODE_PIN="\([0-9.]*\)".*/\1/p' "$SRC/setup-mac.sh" | head -1)"
A="opencode-linux-x64-baseline.tar.gz"
SUM="$(sed -n "s/^ *$V:$A) echo \([0-9a-f]\{64\}\) ;;.*/\1/p" "$SRC/setup-mac.sh" | head -1)"
[ -n "$V" ] && [ -n "$SUM" ] || { echo "FAIL no pinned OpenCode version or checksum for $A in setup-mac.sh"; exit 1; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
got=0; for try in 1 2 3 4 5 6 7 8; do   # a slow connection cuts the download off: go on where it stopped (the checksum below decides)
  curl -fsSL -C - -m 600 -o "$W/$A" "https://github.com/anomalyco/opencode/releases/download/v$V/$A" && { got=1; break; }; sleep 5; done
[ "$got" = 1 ] || { echo "FAIL could not download OpenCode $V"; exit 1; }
echo "$SUM  $W/$A" | sha256sum -c --quiet - || { echo "FAIL OpenCode $V does not match the setup's checksum"; exit 1; }
tar -xzf "$W/$A" -C "$W"; OC="$(find "$W" -type f -name opencode | head -1)"; chmod +x "$OC"
FAIL=0
echo "== free-AI switch (OpenCode $V)"
# 150 s per answer: the first answer after a switch took up to 78 s here (2026-12-23)
out="$(MS_TEST_WAIT=150 bash "$SRC/tests/free-ai-switch/run.sh" "$OC" 2>&1)"; echo "$out" | grep -E '^(PASS|FAIL|ALL|TIMEOUT|INCONCLUSIVE)'
echo "$out" | grep -q '^ALL PASS' || FAIL=1
echo "== control: without the add-on the same test must FAIL (not only time out)"
if MS_TEST_NO_PLUGIN=1 bash "$SRC/tests/free-ai-switch/run.sh" "$OC" 2>&1 | grep -q '^FAIL '; then
  echo "PASS control fails without the add-on"; else echo "FAIL control did not fail without the add-on"; FAIL=1; fi
echo "== start page"
out="$(python3 "$SRC/tests/startpage/test_startpage.py" 2>&1)"; echo "$out" | tail -3
echo "$out" | grep -q 'ALL PASS' || FAIL=1
[ "$FAIL" = 0 ] && echo "ALL PASS" || { echo "SOME FAILED"; exit 1; }
