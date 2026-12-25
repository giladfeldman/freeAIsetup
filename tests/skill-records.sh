#!/usr/bin/env bash
# The settings folder of an optional AI skill (article-finder, consult) is recorded for the uninstall only when this
# run made a skill folder and the settings were not there before: a different skill of that name, or one the student
# installed, keeps its settings. Exit 3 with a new folder: another assistant's folder held a different skill.
# Offline, seconds; a throw-away home.   bash tests/skill-records.sh [setup-mac.sh]
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; SRC="${1:-$ROOT/setup-mac.sh}"; W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT; PASS=0; BAD=0
{ for f in af_dirs consult_dirs install_article_finder install_consult; do sed -n "/^$f() {/,/^}/p" "$SRC" | awk 'NR>1 && /^(af_here|consult_here)\(/ {exit} {print}'; done; } > "$W/lib.sh"
one() { # $1 part, $2 name, $3 function, $4 exit code of the install, $5 settings there before: had or new, $6 skill folder: made (by this run), there (before) or none, $7 want
  rm -rf "$W/h"; mkdir -p "$W/h/.config"; [ "$5" = had ] && mkdir -p "$W/h/.config/$2"; [ "$6" = there ] && mkdir -p "$W/h/.agents/skills/$2"
  got="$(HOME="$W/h" XDG_CONFIG_HOME="" DRY_RUN=0 BLOCKED="" LOG_FILE="$W/log" RC="$4" LIB="$W/lib.sh" FN="$3" PART="$1" NAME="$2" SK="$6" bash -c '
    step() { :; }; skip() { :; }; ok() { :; }; warn() { :; }; fail() { :; }; part_name() { :; }; have() { return 0; }
    has_part() { [ "$1" = "$PART" ]; }; py() { [ "$SK" = made ] && mkdir -p "$HOME/.agents/skills/$NAME"; return "$RC"; }
    record_install() { printf "%s %s %s;" "$1" "$2" "${3#"$HOME"/}"; }
    . "$LIB"; "$FN"')"
  if [ "$got" = "$7" ]; then PASS=$((PASS+1)); echo "PASS $2, install exit $4, settings $5, folder $6"; else BAD=$((BAD+1)); echo "FAIL $2, install exit $4, settings $5, folder $6: got [$got], want [$7]"; fi
}
for s in "articles article-finder install_article_finder" "consult consult install_consult"; do set -- $s
  k="$1 dir .agents/skills/$2;"; c="$1 dir .config/$2;"
  one $1 $2 $3 0 new made "$k$c"; one $1 $2 $3 0 had made "$k"; one $1 $2 $3 0 new there ""; one $1 $2 $3 1 new none ""
  one $1 $2 $3 3 new there ""; one $1 $2 $3 3 new made "$k$c"; one $1 $2 $3 3 had made "$k"; done
one consult consult install_consult 4 new made "consult dir .agents/skills/consult;consult dir .config/consult;"
echo "RESULT pass=$PASS fail=$BAD"; [ "$BAD" = 0 ]
