#!/usr/bin/env bash
# setup-mac.sh reads OpenCode's version from the first output line that is a version (d-1716fb: a notice printed before
# the version line made a newer OpenCode unreadable, and the setup replaced it with the older pinned one), and leaves
# an OpenCode in ~/.opencode/bin that says no version as it is. Offline, seconds.
#   bash tests/oc-version.sh [setup-mac.sh to test]
setup="${1:-$(dirname "$0")/../setup-mac.sh}"
pass=0; fail=0
check() { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1 (got '$2', want '$3')"; fail=$((fail+1)); fi; }
eval "$(sed -n '/^oc_version() {/,/^}/p' "$setup")"
check "plain 2.x line" "$(oc_version 'opencode v2.4.2')" "2.4.2"
check "1.x line" "$(oc_version '1.19.5')" "1.19.5"
check "notice before the version line" "$(oc_version "$(printf 'A new version is available\nopencode v2.9.0')")" "2.9.0"
check "two version lines: the first" "$(oc_version "$(printf 'opencode v2.9.0\n1.0.0')")" "2.9.0"
check "no version at all" "$(oc_version 'Error: something went wrong')" ""
check "a four-part number is not a version" "$(oc_version '10.0.0.1')" ""
grep -q 'did not say its version, so it was left as it is' "$setup"; check "an unreadable OpenCode in ~/.opencode/bin is left as it is" "$?" "0"
echo "RESULT pass=$pass fail=$fail"
exit "$fail"
