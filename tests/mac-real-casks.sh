#!/bin/bash
# tests/mac-real.sh counts as a cask's own only what the cask installs, never a path its uninstall or zap step only
# names for removal (d-ed476e). Runs that script's cask-reading Python on a made-up cask; offline, no Mac needed.
#   bash tests/mac-real-casks.sh [<mac-real.sh>]   (another copy = the old code)
set -u
SRC="${1:-$(cd "$(dirname "$0")" && pwd)/mac-real.sh}"
PY="$(command -v python3 || command -v python)"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1"; fi; }
code="$(sed -n "/python3 -c '\$/,/walk(c.get(\"artifacts\", \[\]))'/p" "$SRC" | sed '1d' | sed "s/' | while IFS.*//")"
check "the cask-reading code was found in mac-real.sh" "[ -n \"\$code\" ]"
cask='{"casks": [{"artifacts": [{"uninstall": [{"pkgutil": "org.example.pkg", "delete": ["/usr/bin/example", "/Applications/Old.app"]}]},
  {"app": ["Example.app"]}, {"binary": ["/opt/example/bin/example"]}, {"zap": [{"trash": ["/Library/Example"]}]}]}]}'
out="$(printf '%s' "$cask" | "$PY" -c "$code" 2>&1 | tr -d '\r')"
T="$(printf '\t')"
has() { printf '%s\n' "$out" | grep -qxF "$1"; }
check "an installed app is the cask's own" "has 'APP${T}Example.app'"
check "an installed binary is the cask's own" "has 'PATH${T}/opt/example/bin/example'"
check "the receipt its uninstall names is read" "has 'PKGUTIL${T}org.example.pkg'"
check "a path named only for removal is not the cask's own" "! has 'PATH${T}/usr/bin/example' && ! has 'PATH${T}/Library/Example'"
check "an app named only for removal is not the cask's own" "! has 'APP${T}Old.app'"
check "removal-only paths are listed instead" "has 'REMOVAL${T}/usr/bin/example' && has 'REMOVAL${T}/Library/Example'"
echo "mac-real-casks.sh: $pass passed, $fail failed"
[ "$fail" = 0 ] || { printf 'output was:\n%s\n' "$out"; exit 1; }
