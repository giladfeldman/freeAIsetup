#!/bin/bash
# What the setup does with an unexpected answer, a damaged record of installed programs, or a folder it cannot write to
# (Mac/Linux code; the Windows twin is tests/hardening.ps1). Runs in the Docker test image, offline, on scratch folders:
#   docker run --rm --network none -v <this folder>:/src:ro metascience-setup-test bash /src/tests/hardening.sh
[ -e /etc/metascience-test-image ] || { echo "Refused: this test installs and deletes in the home folder. Run it only in the Docker test image (tests/run-tests.ps1)."; exit 2; }
set -u
S="${1:-/src}"; W="$(mktemp -d)"; export HOME="$W/home" TMPDIR="$W/tmp"; mkdir -p "$HOME" "$TMPDIR"; T="$(printf '\t')"
pass=0; failn=0
check() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; failn=$((failn+1)); fi; }
fn() { awk -v n="$1" 'index($0, n "() {") == 1 { p = 1 } p { print } p && /^}/ { exit }' "$S/setup-mac.sh"; }

# 1. a report is sent only on Enter or a typed yes; every other answer sends nothing
FAILED=1; DRY_RUN=0; ASSUME_YES=0; upload_log() { echo "SENT-REPORT"; }; start_doctor() { echo "HELPER-STARTED"; }
eval "$(fn offer_help | sed 's/\[ -t 0 \]/true/')"
for a in "" y Y yes Yes YES; do r="$(printf '%s\nn\n' "$a" | offer_help)"; check "report question, answer [$a]: sent" 'case "$r" in *SENT-REPORT*) true ;; *) false ;; esac'; done
for a in n N no No NO nope never "no thanks" "n o" q x; do r="$(printf '%s\n%s\n' "$a" "$a" | offer_help)"
  check "report and helper questions, answer [$a]: neither" 'case "$r" in *SENT-REPORT*|*HELPER-STARTED*) false ;; *) true ;; esac'; done
r="$(offer_help < /dev/null)"; check "no keyboard: nothing sent" 'case "$r" in *SENT-REPORT*) false ;; *) true ;; esac'
line="$(grep -n 'return 0 ;; esac' "$S/install.sh" | grep 'case "$a"' | head -1 | cut -d: -f2-)"
sent() { a="$1"; eval "$line"; echo SENT; }
for a in "" y Yes; do check "install.sh, answer [$a]: sent" '[ "$(sent "$a")" = SENT ]'; done
for a in n No NO nope q; do check "install.sh, answer [$a]: not sent" '[ -z "$(sent "$a")" ]'; done

# 2. the uninstall refuses a record line it cannot trust, says so, keeps it in the record, and still removes the rest
export MS_STATE_DIR="$W/state" MS_TEST_FAKE_UNINSTALL=1
un() { # $1 = part, $2 = kind, $3 = target. A good line (folder ok-dir) of the same part is always there too.
  rm -rf "$MS_STATE_DIR" "$W/ok-dir"; mkdir -p "$MS_STATE_DIR/pack" "$HOME/Documents/thesis" "$HOME/a/b" "$W/ok-dir"; : > "$HOME/Documents/thesis/x.txt"
  printf '%s\n' "$1$T$2$T$3" "$1${T}dir$T$W/ok-dir" "zz${T}dir$T/none" > "$MS_STATE_DIR/installed.tsv"; rm -f "$TMPDIR"/metascience-uninstall-*.log
  ( cd "$W" && bash "$S/lib/uninstall-mac.sh" --parts="$1" --yes ) > "$W/out.txt" 2>&1; rc=$?; }
refused() { [ "$rc" = 1 ] && [ -f "$HOME/Documents/thesis/x.txt" ] && grep -q "FAIL" "$W/out.txt" && [ ! -e "$W/ok-dir" ] && grep -qF "$2$T$3" "$MS_STATE_DIR/installed.tsv" && ! grep -h "would run" "$TMPDIR"/metascience-uninstall-*.log | grep -qF -- "$3"; }
while IFS='|' read -r p k t; do t="${t//@H/$HOME}"; un "$p" "$k" "$t"; check "uninstall refuses: $k $t" 'refused "$p" "$k" "$t"'; done <<'EOF'
quarto|dir|@H/Documents
quarto|dir|@H/Documents/
quarto|dir|@H/a/b/../../Documents
quarto|dir|@H
quarto|dir|/
quarto|dir|/usr
quarto|dir|Documents
quarto|file|@H/Documents
rstudio|pkgdir|@H/Documents
rstudio|clt|@H/Documents
r|rpkg|x'); cat('y
core|brew|--force
core|cask|a b
core|apt|-y
vscode|vsext|*
quarto|mystery|@H/Documents
EOF
unset MS_TEST_FAKE_UNINSTALL; export PATH="$W/stub:$PATH"; mkdir -p "$W/stub"
printf '#!/bin/bash\necho "$*" >> "%s/sudo.txt"\n' "$W" > "$W/stub/sudo"; printf '#!/bin/bash\nexit 1\n' > "$W/stub/crontab"; chmod +x "$W/stub/"*
mkdir -p "$HOME/thing"; un rstudio pkgdir "$HOME/thing"; check "a real uninstall never uses sudo outside the setup's own system folders" '[ ! -e "$W/sudo.txt" ] && [ "$rc" = 1 ]'
export MS_TEST_FAKE_UNINSTALL=1; un quarto dir "$HOME/.config/quarto-x"; check "an ordinary record: nothing refused, exit 0" '[ "$rc" = 0 ] && [ ! -e "$W/ok-dir" ]'

# 3. the updater says what happened: a pack folder that cannot be written is a failure, never "rolled back" or "updated"
mk() { rm -rf "$W/b"; mkdir -p "$W/b/pack/update" "$W/b/pack-previous/update"; cp "$S/update/update.sh" "$W/b/pack/update/"; cp "$S/update/update.sh" "$W/b/pack-previous/update/"; echo 2 > "$W/b/pack/VERSION"; echo 1 > "$W/b/pack-previous/VERSION"; }
mk; bash "$W/b/pack/update/update.sh" --rollback > "$W/out.txt" 2>&1; rc=$?; check "rollback: exit 0 and the old version is back" '[ "$rc" = 0 ] && [ "$(cat "$W/b/pack/VERSION")" = 1 ]'
mk; chmod 555 "$W/b/pack"; bash "$W/b/pack/update/update.sh" --rollback > "$W/out.txt" 2>&1; rc=$?; chmod 755 "$W/b/pack"
check "rollback into a folder that cannot be written: exit 1, not called done" '[ "$rc" = 1 ] && ! grep -q "rolled back" "$W/out.txt" "$W/b/update-log.txt"'

# 4. the PATH line: a longer folder name or a comment does not count as "already there"; an unsafe name is not written
STATE_DIR="$W/st"; PLATFORM=linux; RUN_START=0; warn() { echo "WARN $*" >> "$W/warn.txt"; }; eval "$(fn record_install)"; eval "$(fn names_dir)"; eval "$(fn add_path)"
has() { grep -cF "export PATH=\"$1:" "$HOME/.zprofile"; }
mkdir -p "$W/t/bin" "$W/t/c" "$W/t/own"; : > "$HOME/.profile"; printf 'export PATH="%s-old:$PATH"\n# %s\nexport PATH=%s:$PATH\n' "$W/t/bin" "$W/t/c" "$W/t/own" > "$HOME/.zprofile"
add_path "$W/t/bin"; check "PATH: a folder whose longer namesake is there is still added" '[ "$(has "$W/t/bin")" = 1 ]'
add_path "$W/t/bin"; check "PATH: added once" '[ "$(has "$W/t/bin")" = 1 ]'
add_path "$W/t/c"; check "PATH: a comment does not count" '[ "$(has "$W/t/c")" = 1 ]'
add_path "$W/t/own"; check "PATH: the student's own line counts" '[ "$(has "$W/t/own")" = 0 ]'
d="$W/t/x\$(echo hi > $W/ran)y"; mkdir -p "$d" 2>/dev/null; add_path "$d"; bash -c ". '$HOME/.profile'; . '$HOME/.zprofile'" 2>/dev/null; check "PATH: a folder name never runs as code at login" '[ ! -e "$W/ran" ]'
rm -f "$W/warn.txt"; chmod 444 "$STATE_DIR/installed.tsv"; record_install quarto dir /new; check "a record that cannot be written is said" 'grep -q "/new" "$W/warn.txt"'

# 5. the package folder of R is never part of the R code (an apostrophe in its name ended the text)
check "install_r_packages: no folder name inside R code" '! fn install_r_packages | grep -q "lib.loc=.\$lib\|lib=.\$lib"'
# 6. course files that could not be copied are a failure, never "OK Course folder"
KIT_DIR="$W/kit"; mkdir -p "$KIT_DIR/check"; : > "$KIT_DIR/a.md"; : > "$KIT_DIR/check/b.py"; step() { :; }; ok() { echo "OK $*"; }; fail() { echo "FAIL-ROW $*"; }; run() { "$@" 2>/dev/null; }
is_tool() { return 1; }; eval "$(fn setup_course_folder)"
COURSE_DIR="$W/course1"; r="$(setup_course_folder)"; check "course folder: copied, OK" 'case "$r" in *"OK Course folder"*) true ;; *) false ;; esac'
COURSE_DIR="$W/course2"; mkdir "$COURSE_DIR"; chmod 555 "$COURSE_DIR"; r="$(setup_course_folder)"; check "course folder that cannot be written: a failure" 'case "$r" in *"FAIL-ROW Course folder 2 course"*) true ;; *) false ;; esac'
COURSE_DIR="$W/course3"; mkdir -p "$COURSE_DIR/check"; echo mine > "$COURSE_DIR/a.md"; echo old > "$COURSE_DIR/check/b.py"
r="$(setup_course_folder)"; check "course folder: the student's own file stays and is no failure" 'case "$r" in *"OK Course folder"*) [ "$(cat "$COURSE_DIR/a.md")" = mine ] && cmp -s "$KIT_DIR/check/b.py" "$COURSE_DIR/check/b.py" ;; *) false ;; esac'
cp() { case "$2" in *.bak) command cp "$@" ;; *) return 1 ;; esac; }; echo old > "$COURSE_DIR/check/b.py"
r="$(setup_course_folder)"; check "course file that could not be replaced: a failure that names it" 'case "$r" in *"FAIL-ROW Course folder 1 course"*"check/b.py"*) true ;; *) false ;; esac'
cp() { printf x > "$2"; }; COURSE_DIR="$W/course4"; echo longer > "$KIT_DIR/a.md"
r="$(setup_course_folder)"; check "course file copied only in part: a failure" 'case "$r" in *"FAIL-ROW Course folder"*) true ;; *) false ;; esac'
unset -f cp
# 7. a run with a warning does not end with "Everything works"
say() { echo "$*"; }; report_file() { :; }; has_part() { return 1; }; G=""; B=""; N=""; Y=""; R=""; FAILED=0; LOG_FILE=x; eval "$(fn summary)"
RESULTS="OK|a|b"; r="$(summary)"; check "summary without a warning: everything works" 'case "$r" in *"Everything works"*) true ;; *) false ;; esac'
RESULTS="OK|a|b
WARN|c|d"; r="$(summary)"; check "summary with a warning: says so" 'case "$r" in *"Everything works"*) false ;; *"gave a warning"*) true ;; *) false ;; esac'
echo "hardening.sh: $pass passed, $failn failed"; [ "$failn" = 0 ]
