#!/bin/bash
# What the Mac setup makes outside any installer's files is recorded, and the uninstall removes it (real Macs,
# 2026-12-04: ~/.config/metascience with the AI keys, ~/.matplotlib, ~/.config/uv and a new ~/.zprofile stayed).
# Offline; HOME is a scratch folder and other programs' removers are only named (MS_TEST_FAKE_UNINSTALL).
#   bash tests/side-records.sh [<folder with setup-mac.sh and lib/>]   (another folder = the old code)
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1"; fi; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
T="$(printf '\t')"
# the setup side: lift record_install, add_path and the side-folder helpers
{ sed -n '/^record_install() {/,/^recorded_paths() {/p' "$ROOT/setup-mac.sh" | sed '$d'
  sed -n '/^side_dirs() {/,/^  done; return 0; }/p' "$ROOT/setup-mac.sh"
  sed -n '/^names_dir() {/,/^}/p; /^add_path() {/,/^}/p' "$ROOT/setup-mac.sh"; } > "$W/f.sh"
(
  export HOME="$W/home"; mkdir -p "$HOME/.config/uv"   # uv's folder was there before the setup
  STATE_DIR="$W/state"; DRY_RUN=0; PLATFORM=mac; RUN_START=$(( $(date +%s) - 2 ))
  . "$W/f.sh"
  SIDE_BEFORE="$(side_dirs | while IFS= read -r d; do [ -e "$d" ] && echo "$d"; done)"
  record_side before 2>/dev/null
  mkdir -p "$HOME/.matplotlib" "$HOME/.config/metascience" "$HOME/.local/share/uv/python"   # what the check makes
  add_path "$W/tool/bin" core
  record_side after 2>/dev/null
) > "$W/setup-out.txt" 2>&1
R="$W/state/installed.tsv"
check "the setup's keys folder is recorded" "grep -qxF \"core${T}dir${T}$W/home/.config/metascience\" \"$R\""
check "the AI switch's state folder is recorded before it exists" "grep -qxF \"core${T}dir${T}$W/home/.local/state/metascience\" \"$R\""
check "matplotlib's folder, made by this run, is recorded" "grep -qxF \"core${T}dir${T}$W/home/.matplotlib\" \"$R\""
check "uv's data folder, made by this run, is recorded" "grep -qxF \"core${T}dir${T}$W/home/.local/share/uv\" \"$R\""
check "uv's folder, there before, is not recorded" "! grep -qF '.config/uv' \"$R\""
check "a ~/.zprofile the setup created is recorded" "grep -qxF \"core${T}rcfile${T}$W/home/.zprofile\" \"$R\""
# the uninstall side
(
  export HOME="$W/home" MS_STATE_DIR="$W/state" MS_TEST_FAKE_UNINSTALL=1
  mkdir -p "$W/state/pack"; rm -rf "$W/tool"            # the tool's folder is gone, so its PATH line goes
  printf 'alias ll="ls -l"\n' >> "$HOME/.bash_profile"  # the student added a line of their own to this one
  printf 'core\trcfile\t%s\n' "$HOME/.bash_profile" >> "$W/state/installed.tsv"
  bash "$ROOT/lib/uninstall-mac.sh" --parts=all --yes
) > "$W/un-out.txt" 2>&1
check "uninstall exit 0" "grep -q '^Done.' \"$W/un-out.txt\" || { cat \"$W/un-out.txt\"; false; }"
check "keys folder removed" "[ ! -e \"$W/home/.config/metascience\" ]"
check "matplotlib folder removed" "[ ! -e \"$W/home/.matplotlib\" ]"
check "uv's data folder removed" "[ ! -e \"$W/home/.local/share/uv\" ]"
check "uv's own earlier folder kept" "[ -d \"$W/home/.config/uv\" ]"
check "the empty ~/.zprofile the setup made is gone, with its copy" "[ ! -e \"$W/home/.zprofile\" ] && [ ! -e \"$W/home/.zprofile.metascience-backup\" ]"
check "a start-up file with the student's own line stays, without the setup's line" "grep -qx 'alias ll=\"ls -l\"' \"$W/home/.bash_profile\" && ! grep -q 'MetaScience setup' \"$W/home/.bash_profile\""
check "nothing of the setup's record is left" "[ ! -e \"$W/state\" ]"
echo "side-records.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
