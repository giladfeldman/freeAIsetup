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
for c in "yes|/home/a/.local/share/uv/tools/mistral-vibe/bin/python /home/a/.local/bin/vibe 2.24.0" "yes|vibe.exe 2.24.0" "no|goodvibe 1.0.0" "no|vibe player 1.0.0" "no|my vibe 1.2.3" "no|vibe 3.2.7 or later is needed"; do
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

# Sign-in and settings folders are recorded after the install and only when it worked: after a failed one the student may
# install and sign in by themselves, and the uninstall would delete that sign-in (2026-12-23)
{ sed -n '/^new_signins() {/,/^}/p' "$ROOT/setup-mac.sh"; sed -n '/^record_signins() {/,/^}/p' "$ROOT/setup-mac.sh"
  sed -n '/^install_extras() {/,/^}/p' "$ROOT/setup-mac.sh"; sed -n '/^install_vibe() {/,/^}/p' "$ROOT/setup-mac.sh"; } > "$W/extras.sh"
extras() { # $1 = commands whose install works, $2 = folders there before, $3 = parts: prints what is recorded, home folder left out
  rm -rf "$W/eh" "$W/uvt" "$W/uvb" "$W/est"; mkdir -p "$W/eh" "$W/uvb" "$W/est"; local x; for x in $2; do mkdir -p "$W/$x"; done
  [ "${4:-}" != receipt ] || : > "$W/uvt/mistral-vibe/uv-receipt.toml"
  ( HOME="$W/eh"; unset XDG_CONFIG_HOME; PLATFORM=mac; WEB_PKGS="a:vercel b:neonctl c:railway"; CODEX_PKG=d:codex; CLAUDE_PKG=e:claude; THERE=" "; WORKS=" $1 "
    VIBE_PKG=x; VIBE_CUTOFF=x; DRY_RUN=0; LOG_FILE="$W/log.txt"; STATE_DIR="$W/est"
    step() { :; }; skip() { :; }; say() { :; }; ok() { :; }; fail() { :; }; add_path() { :; }; install_gh() { :; }; part_name() { :; }; is_tool() { have "$1" && [ "$1" != "${PARTIAL:-}" ]; }
    warn() { echo "WARN $2"; }; has_part() { case " $PARTS_T " in *" $1 "*) return 0 ;; esac; return 1; }; PARTS_T="$3"
    have() { [ "$1" = uv ] && return 0; case "$THERE" in *" $1 "*) return 0 ;; esac; return 1; }
    npm_tools() { shift 3; local i; for i in "$@"; do case "$WORKS" in *" ${i##*:} "*) THERE="$THERE${i##*:} " ;; esac; done; }
    uv() { case "$*" in *--bin*) echo "$W/uvb" ;; *) echo "$W/uvt" ;; esac; }
    run() { case "$WORKS" in *" vibe "*) mkdir -p "$W/uvt/mistral-vibe"; for i in vibe vibe-acp vibe-app-server; do : > "$W/uvb/$i"; done; THERE="${THERE}vibe " ;; *) return 2 ;; esac; }
    record_install() { local p="${3#"$W"/}"; echo "$1 $2 ${p#eh/}"; }
    . "$W/extras.sh"; install_extras ) 2>&1 | sort | tr '\n' ',' | sed 's/,$//'
}
extra() { out="$(extras "$2" "$3" "$4" "${6:-}")"; case "$out" in $5) check "$1" true ;; *) check "$1 (got: $out)" false ;; esac; }
ALL4="web codex claude vibe"
extra "every install failed: no sign-in folder recorded" "" "" "$ALL4" ""
extra "only vercel installed" vercel "" "$ALL4" "web dir Library/Application Support/com.vercel.cli,web dir Library/Caches/com.vercel.cli"
extra "only neonctl installed" neonctl "" "$ALL4" "web dir .config/neon"
extra "only railway installed" railway "" "$ALL4" "web dir .railway"
extra "only codex installed" codex "" "$ALL4" "codex dir .codex"
extra "only claude installed" claude "" "$ALL4" "claude dir .claude,claude file .claude.json"
extra "only vibe installed" vibe "" "$ALL4" "vibe dir .vibe,vibe dir uvt/mistral-vibe,vibe file uvb/vibe,vibe file uvb/vibe-acp,vibe file uvb/vibe-app-server"
extra "sign-in folders from before are never recorded" "codex claude vibe" "eh/.codex eh/.claude eh/.vibe" "codex claude vibe" "claude file .claude.json,vibe dir uvt/mistral-vibe,vibe file uvb/vibe,vibe file uvb/vibe-acp,vibe file uvb/vibe-app-server"
extra "the student's own vibe outside PATH: said, not replaced, nothing recorded" vibe "uvt/mistral-vibe" vibe "WARN already installed with uv*" receipt
extra "vibe after a run that was cut off: the half-made folder is recorded too" vibe "uvt/mistral-vibe" vibe "vibe dir .vibe,vibe dir uvt/mistral-vibe,*"
PARTIAL=codex; extra "codex: the install left a command that does not answer as codex: its sign-in folder is not recorded" "codex claude" "" "codex claude" "claude dir .claude,claude file .claude.json"; PARTIAL=""
# Vibe's date limit is dropped only when the limit is what failed (uv's own words, read 2026-12-31), never after a lost connection
vibe_runs() { # $1 = what uv says when it fails with the date limit: prints how often uv ran
  rm -rf "$W/vr"; mkdir -p "$W/vr/uvt" "$W/vr/uvb"; : > "$W/vr/log"; : > "$W/vr/n"
  ( HOME="$W/vr"; DRY_RUN=0; LOG_FILE="$W/vr/log"; STATE_DIR="$W/vr"; VIBE_PKG=x; VIBE_CUTOFF=2026-12-20; SAYS="$1"
    ok() { :; }; fail() { :; }; warn() { :; }; add_path() { :; }; record_install() { :; }; is_tool() { return 1; }; have() { [ "$1" = uv ]; }
    uv() { case "$*" in *--bin*) echo "$W/vr/uvb" ;; *) echo "$W/vr/uvt" ;; esac; }
    run() { echo x >> "$W/vr/n"; case "$*" in *--exclude-newer*) echo "$SAYS" >> "$LOG_FILE"; return 1 ;; esac; return 0; }
    echo "an older line: missing an upload date" >> "$LOG_FILE"; . "$W/extras.sh"; install_vibe ) >/dev/null 2>&1
  wc -l < "$W/vr/n" | tr -d ' '
}
n="$(vibe_runs "warning: x.whl is missing an upload date, but user provided: 2026-12-20")"
check "Vibe: a mirror without upload dates: once more without the date limit" '[ "$n" = 2 ]'
n="$(vibe_runs "error: Failed to fetch: https://pypi.org/simple/x/")"
check "Vibe: a lost connection: not installed with untested packages" '[ "$n" = 1 ]'
# the GitHub CLI: its download unpacks with gh in it, or without
gh_rec() { # $1 = yes | no: is gh in the archive
  rm -rf "$W/gh"; mkdir -p "$W/gh/home"
  ( HOME="$W/gh/home"; DRY_RUN=0; BLOCKED=" "; PLATFORM=linux; ARCH_ID=x64; GH_VERSION=t; LOG_FILE="$W/log.txt"
    ok() { :; }
    fail() { :; }
    warn() { :; }
    say() { :; }
    add_path() { :; }
    have() { return 1; }
    is_tool() { return 1; }
    not_tool() { :; }
    retry() { :; }
    sha256_of() { echo x; }
    gh_sha256() { echo x; }
    tar() { [ "$GH_IN" = no ] || { mkdir -p "$4/g/bin"; echo x > "$4/g/bin/gh"; }; }; GH_IN="$1"
    record_install() { echo "$1 $2 ${3#"$HOME"/}"; }
    eval "$(sed -n '/^install_gh() {/,/^}/p' "$ROOT/setup-mac.sh")"; install_gh ) 2>/dev/null | sort | tr '\n' ','
}
out="$(gh_rec no)"; check "GitHub CLI, gh not unpacked: its sign-in folder not recorded (got: $out)" 'case "$out" in *config/gh*) false ;; *metascience-web*) true ;; *) false ;; esac'
out="$(gh_rec yes)"; check "GitHub CLI installed: its sign-in folder recorded (got: $out)" 'case "$out" in *config/gh*) true ;; *) false ;; esac'
echo "tool-identity.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
