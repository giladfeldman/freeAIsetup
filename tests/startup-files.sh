#!/bin/bash
# The Mac/Linux setup never creates a shell start-up file that hides one the student already has (d-9aba29).
# A login bash reads only the FIRST of ~/.bash_profile, ~/.bash_login, ~/.profile; a new ~/.bash_profile made bash
# skip ~/.profile (on Linux and in a Codespace that file loads ~/.bashrc). The PATH line goes into the file bash
# already reads, and the uninstall takes it out of that file again. Offline; HOME is a scratch folder.
#   bash tests/startup-files.sh [<folder with setup-mac.sh and lib/>]   (another folder = the old code)
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1"; fi; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
{ sed -n '/^record_install() {/,/^recorded_paths() {/p' "$ROOT/setup-mac.sh" | sed '$d'
  sed -n '/^names_dir() {/,/^}/p; /^add_path() {/,/^}/p' "$ROOT/setup-mac.sh"; } > "$W/f.sh"
setup() { # $1 = case folder, $2 = platform; the files already in its home are made by the caller
  ( export HOME="$W/$1/home"; STATE_DIR="$W/$1/state"; DRY_RUN=0; PLATFORM="$2"; RUN_START=$(date +%s)
    . "$W/f.sh"; mkdir -p "$W/$1/tool/bin"; add_path "$W/$1/tool/bin" core ) > "$W/$1.out" 2>&1
}
line() { grep -qF "$W/$1/tool/bin" "$W/$1/home/$2" 2>/dev/null; }
# 1: the student has only ~/.profile (a Linux or Codespace account)
mkdir -p "$W/p/home"; printf '. "$HOME/.bashrc"\n' > "$W/p/home/.profile"; setup p linux
check "no ~/.bash_profile is made when ~/.profile is there" "[ ! -e \"$W/p/home/.bash_profile\" ]"
check "the PATH line goes into ~/.profile" "line p .profile"
check "the student's own line in ~/.profile stays" "grep -qx '. \"\$HOME/.bashrc\"' \"$W/p/home/.profile\""
check "control: ~/.bashrc still gets the line on Linux" "line p .bashrc"
# 2: only ~/.bash_login
mkdir -p "$W/l/home"; : > "$W/l/home/.bash_login"; setup l mac
check "no ~/.bash_profile is made when ~/.bash_login is there" "[ ! -e \"$W/l/home/.bash_profile\" ]"
check "the PATH line goes into ~/.bash_login" "line l .bash_login"
# 3: ~/.bash_profile exists: it is the one bash reads
mkdir -p "$W/b/home"; : > "$W/b/home/.bash_profile"; : > "$W/b/home/.profile"; setup b mac
check "an existing ~/.bash_profile gets the line" "line b .bash_profile"
check "~/.profile is left alone when ~/.bash_profile is read first" "! line b .profile"
# 4: none of them: ~/.bash_profile is made (and recorded, so the uninstall can remove it)
mkdir -p "$W/n/home"; setup n mac
check "with no bash start-up file, ~/.bash_profile is made" "line n .bash_profile"
check "control: ~/.zprofile gets the line too" "line n .zprofile"
check "the new ~/.bash_profile is recorded" "grep -qF \"rcfile$(printf '\t')$W/n/home/.bash_profile\" \"$W/n/state/installed.tsv\""
# the uninstall takes the line out of ~/.profile again, once the tool's folder is gone
( export HOME="$W/p/home" MS_STATE_DIR="$W/p/state" MS_TEST_FAKE_UNINSTALL=1
  mkdir -p "$W/p/state/pack"; rm -rf "$W/p/tool"
  bash "$ROOT/lib/uninstall-mac.sh" --parts=all --yes ) > "$W/un.out" 2>&1
check "uninstall exit 0" "grep -q '^Done.' \"$W/un.out\" || { cat \"$W/un.out\"; false; }"
check "the uninstall took the PATH line out of ~/.profile" "! grep -q 'MetaScience setup' \"$W/p/home/.profile\""
check "and kept the student's own line" "grep -qx '. \"\$HOME/.bashrc\"' \"$W/p/home/.profile\""
echo "startup-files.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
