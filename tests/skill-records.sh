#!/usr/bin/env bash
# The settings folder of an optional AI skill (article-finder, consult) is recorded for the uninstall only when this
# setup's install worked and the folder was not there before: a different skill of that name keeps its own settings.
# Offline, seconds; a throw-away home.   bash tests/skill-records.sh [setup-mac.sh]
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; SRC="${1:-$ROOT/setup-mac.sh}"; W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT; PASS=0; BAD=0
{ for f in af_dirs consult_dirs install_article_finder install_consult; do sed -n "/^$f() {/,/^}/p" "$SRC" | awk 'NR>1 && /^(af_here|consult_here)\(/ {exit} {print}'; done; } > "$W/lib.sh"
one() { # $1 part, $2 name, $3 function, $4 exit code of the install, $5 had (settings there before) or new, $6 want
  rm -rf "$W/h"; mkdir -p "$W/h/.config"; [ "$5" = had ] && mkdir -p "$W/h/.config/$2"
  got="$(HOME="$W/h" XDG_CONFIG_HOME="" DRY_RUN=0 BLOCKED="" LOG_FILE="$W/log" RC="$4" LIB="$W/lib.sh" FN="$3" PART="$1" bash -c '
    step() { :; }; skip() { :; }; ok() { :; }; warn() { :; }; fail() { :; }; part_name() { :; }; have() { return 0; }
    has_part() { [ "$1" = "$PART" ]; }; py() { return "$RC"; }; record_install() { echo "$1 $2 ${3##*/}"; }
    . "$LIB"; "$FN"')"
  if [ "$got" = "$6" ]; then PASS=$((PASS+1)); echo "PASS $2, install exit $4, settings $5"; else BAD=$((BAD+1)); echo "FAIL $2, install exit $4, settings $5: got [$got], want [$6]"; fi
}
for s in "articles article-finder install_article_finder" "consult consult install_consult"; do set -- $s
  one $1 $2 $3 0 new "$1 dir $2"; one $1 $2 $3 0 had ""; one $1 $2 $3 1 new ""; one $1 $2 $3 3 new ""; done
one consult consult install_consult 4 new "consult dir consult"
echo "RESULT pass=$PASS fail=$BAD"; [ "$BAD" = 0 ]
