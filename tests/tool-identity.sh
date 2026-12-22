#!/usr/bin/env bash
# A command name alone can belong to another program (d-adf45b; VS Code's "code" was taken by another editor, d-b3f7bf).
# Tested as a class: every tool the Mac/Linux setup takes as "already installed" by its command name (node, gh, codex,
# vercel, neonctl, railway, claude, vibe), each as the real tool (its real --version answer, read 2026-12-03) and as another
# program with that name. The real one stays "already installed"; the other is named in a WARN and nothing is added.
#   bash tests/tool-identity.sh [<folder with setup-mac.sh>]   (another folder = the old code)
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1"; fi; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT

# the functions under test, lifted from the script
{ sed -n '/^have()  {/,/^retry() {/p' "$ROOT/setup-mac.sh" | sed '$d'
  sed -n '/^install_gh() {/,/^}/p' "$ROOT/setup-mac.sh"
  sed -n '/^npm_tools() {/,/^}/p' "$ROOT/setup-mac.sh"
  sed -n '/^install_vibe() {/,/^}/p' "$ROOT/setup-mac.sh"
} > "$W/lifted.sh"

real_answer() { case "$1" in
  node) echo 'v22.23.5' ;; gh) printf 'gh version 2.94.0 (2026-06-10)\nhttps://github.com/cli/cli/releases/tag/v2.94.0' ;;
  codex) echo 'codex-cli 0.173.0' ;; vercel) printf 'Vercel CLI 58.0.0\n58.0.0' ;; neonctl) echo '2.28.0' ;;
  railway) echo 'railway 5.23.1' ;; claude) echo '2.1.330 (Claude Code)' ;; vibe) echo 'vibe 3.2.7' ;; esac; }

run_case() { # $1 = tool, $2 = real|other: prints what the setup said about it
  local t="$1" kind="$2" bin="$W/bin-$1-$2"; mkdir -p "$bin"
  if [ "$kind" = real ]; then printf '#!/bin/sh\ncat <<"X"\n%s\nX\n' "$(real_answer "$t")" > "$bin/$t"
  else printf '#!/bin/sh\necho "usage: %s [-h] host port"\nexit 2\n' "$t" > "$bin/$t"; fi
  chmod +x "$bin/$t"
  ( PATH="$bin:/usr/bin:/bin"; LOG_FILE="$W/log.txt"; DRY_RUN=1; BLOCKED=" "
    ok() { echo "OK $1: $2"; }; warn() { echo "WARN $1: $2"; }; fail() { echo "FAIL $1: $2"; }; say() { echo "SAY $*"; }
    record_install() { echo "RECORD $*"; }; node_at_least() { return 0; }
    . "$W/lifted.sh"
    case "$t" in
      gh) install_gh ;;
      vibe) install_vibe ;;
      node) if type is_tool >/dev/null 2>&1; then
              if is_tool node; then ok node "already installed"; elif have node; then not_tool node Node.js; fi
            else ok node "already installed"; fi ;;   # the old code: a node on PATH was taken as Node.js
      *) npm_tools web 20.19 "Tools" "pkg@1:$t" ;;
    esac ) 2>&1
}
# the node branch above mirrors setup-mac.sh; make sure the script itself has it in both places it decides Node.js
check "setup-mac.sh decides Node.js by its answer in node_direct and the Homebrew loop" \
  '[ "$(grep -c "is_tool node\|is_tool \"\$f\"" "$ROOT/setup-mac.sh")" -ge 2 ] && [ "$(grep -c "have node; then not_tool node Node.js" "$ROOT/setup-mac.sh")" -ge 2 ]'

for t in node gh codex vercel neonctl railway claude vibe; do
  out="$(run_case "$t" real)"
  check "$t, the real one: already installed" 'case "$out" in *"OK "*"already installed"*) true ;; *) echo "  said: $out"; false ;; esac'
  out="$(run_case "$t" other)"
  check "$t, another program with that name: a WARN, not 'already installed', nothing added" \
    'case "$out" in *"already installed"*|*"npm install"*|*"uv tool install"*|*"download"*) echo "  said: $out"; false ;; *"WARN "*"not "*) true ;; *) echo "  said: $out"; false ;; esac'
done
# Mistral Vibe 2.x puts its Python and folder before its name (read 2026-12-23); a word that only ends in "vibe" is not it
for c in "yes|/home/a/.local/share/uv/tools/mistral-vibe/bin/python /home/a/.local/bin/vibe 2.24.0" "yes|vibe.exe 2.24.0" "no|goodvibe 1.0.0" "no|vibe player 1.0.0" "no|vibe 3.2.7 or later is needed"; do
  mkdir -p "$W/bin-v"; printf '#!/bin/sh\necho "%s"\n' "${c#*|}" > "$W/bin-v/vibe"; chmod +x "$W/bin-v/vibe"
  out="$( PATH="$W/bin-v:/usr/bin:/bin"; LOG_FILE="$W/log.txt"; . "$W/lifted.sh" 2>/dev/null; is_tool vibe && echo yes || echo no )"
  check "vibe answering '${c#*|}': ${c%%|*}" '[ "$out" = "${c%%|*}" ]'
done
# a real tool whose answer starts with a notice line (an update notice) still counts
mkdir -p "$W/bin-notice"; printf '#!/bin/sh\necho "Update available 1.0 -> 2.0"\necho "railway 5.23.1"\n' > "$W/bin-notice/railway"; chmod +x "$W/bin-notice/railway"
out="$( PATH="$W/bin-notice:/usr/bin:/bin"; LOG_FILE="$W/log.txt"; . "$W/lifted.sh" 2>/dev/null; type is_tool >/dev/null 2>&1 && is_tool railway && echo yes )"
check "a notice line before the version: still the real tool" '[ "$out" = yes ]'
# the log names what answered, for a later report
check "the log names the other program and what it said" 'grep -q "not gh itself: .gh --version. said .usage: gh" "$W/log.txt" 2>/dev/null'

# uv and Quarto are judged by their answer too, and the size estimate never counts another program with a tool's
# name as that tool (d-d6c02f; answers read from uv 0.9 and Quarto 1.8)
sed -n '/^part_gb() {/,/^}/p' "$ROOT/setup-mac.sh" > "$W/part_gb.sh"
fake() { # $1 = folder, $2 = command, $3 = what it answers to --version
  mkdir -p "$1"; printf '#!/bin/sh\ncat <<"X"\n%s\nX\n' "$3" > "$1/$2"; chmod +x "$1/$2"; }
for t in uv quarto; do
  case "$t" in uv) ans='uv 0.9.5 (d5f39331a 2025-10-21)' ;; quarto) ans='1.8.25' ;; esac
  fake "$W/id-real-$t" "$t" "$ans"; fake "$W/id-other-$t" "$t" "usage: $t [-h] host port"
  r="$( PATH="$W/id-real-$t:/usr/bin:/bin"; LOG_FILE="$W/log.txt"; . "$W/lifted.sh" 2>/dev/null; is_tool "$t" && echo yes )"
  o="$( PATH="$W/id-other-$t:/usr/bin:/bin"; LOG_FILE="$W/log.txt"; . "$W/lifted.sh" 2>/dev/null; is_tool "$t" && echo yes )"
  check "$t, the real one: is_tool says yes" '[ "$r" = yes ]'
  check "$t, another program with that name: is_tool says no" '[ "$o" != yes ]'
done
check "setup-mac.sh takes uv and Quarto as already installed only by their answer" \
  '[ "$(grep -c "is_tool uv; then ok \"uv\" \"already installed\"" "$ROOT/setup-mac.sh")" -ge 2 ] && [ "$(grep -c "is_tool quarto; then ok \"Quarto\" \"already installed\"" "$ROOT/setup-mac.sh")" -ge 3 ] && ! grep -q "have uv; then ok \"uv\" \"already installed\"\|have quarto; then ok \"Quarto\" \"already installed\"" "$ROOT/setup-mac.sh"'
for t in quarto node codex claude vibe; do
  fake "$W/gb-other-$t" "$t" "usage: $t [-h] host port"
  g="$( PATH="$W/gb-other-$t:/usr/bin:/bin"; LOG_FILE="$W/log.txt"; COURSE_DIR="$W/none"; . "$W/lifted.sh" 2>/dev/null; . "$W/part_gb.sh"; part_gb "$t" )"
  check "size estimate: another program called $t does not count as $t (needs space)" '[ -n "$g" ] && [ "$g" != 0 ]'
done
echo "tool-identity.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
