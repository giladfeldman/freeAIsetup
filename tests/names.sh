#!/usr/bin/env bash
# Names out of what a Mac or Linux student sends, and the report upload itself (production 2026-11-30: a 3-letter
# Chinese user name stayed in a Windows report; a Mac report arrived as two empty headings). Tested as a class: every
# sender (setup-mac.sh scrub for result lines, setup-mac.sh upload_log for the report, install.sh names_out) x every
# name shape (Chinese 3 letters, Chinese 2, accented, plain English) x every form (bare, home folder, /Users/<name>,
# /home/<name>), the rule that a short English name is left, an empty log that says so, and a log with bytes that are
# not valid text (macOS sed stops on those unless LC_ALL=C).
#   bash tests/names.sh [<folder with setup-mac.sh and install.sh>]   (another folder = the old code)
set -u
G= N= B=   # the colour codes upload_log prints with
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1"; fi; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT

# the functions under test, lifted from the scripts
sed -n '/^name_worth() {/,/^send_result() {/p' "$ROOT/setup-mac.sh" | sed '$d' > "$W/scrub.sh"
grep -q '^scrub() {' "$W/scrub.sh" || sed -n '/^scrub() {/,/^send_result() {/p' "$ROOT/setup-mac.sh" | sed '$d' > "$W/scrub.sh"
sed -n '/^upload_log() {/,/^json_s() {/p' "$ROOT/setup-mac.sh" | sed '$d' > "$W/upload.sh"
sed -n '/names_out() {/,/done; printf/p' "$ROOT/install.sh" | sed 's/^ *//' > "$W/names_out.sh"
[ -s "$W/names_out.sh" ] || cat > "$W/names_out.sh" <<'EOF'
names_out() { local t="$1" w tl='~'; t="${t//"$HOME"/$tl}"; for w in "$(id -un)" "$(hostname -s 2>/dev/null)"; do [ "${#w}" -ge 4 ] && t="${t//"$w"/<name>}"; done; printf '%s' "$t"; }
EOF
# old install.sh had no names_out: its report upload used sed and skipped names with other letters (kept to watch fail)
grep -q 'names_out' "$ROOT/install.sh" || cat > "$W/names_out.sh" <<'EOF'
names_out() { local body="$1" w; body="$(printf '%s' "$body" | sed -e "s#$HOME#~#g")"
  for w in "$(id -un)" "$(hostname -s 2>/dev/null)"; do [ "${#w}" -ge 4 ] && case "$w" in *[!A-Za-z0-9._-]*) ;; *) body="$(printf '%s' "$body" | sed "s#$w#<name>#g")" ;; esac; done; printf '%s' "$body"; }
EOF

run_case() { # $1 name; runs every sender on every form, in a subshell with id/hostname/HOME standing in
  local nm="$1"
  ( export LANG=en_US.UTF-8
    id() { printf '%s\n' "$TEST_USER"; }; hostname() { printf '%s\n' "$TEST_HOST"; }
    TEST_USER="$nm"; TEST_HOST="mac-$nm"; HOME="/Users/$nm"
    . "$W/scrub.sh"; . "$W/names_out.sh"; . "$W/upload.sh"
    have() { command -v "$1" >/dev/null 2>&1; }
    log_platform() { echo mac; }; say() { :; }; report_file() { echo x; }
    log_box_post() { cat > "$W/posted.txt"; echo ID1; }
    COURSE_DIR="$W/course"; mkdir -p "$COURSE_DIR"; SETUP_VERSION=t
    for form in "OpenCode said: $nm could not" "log: $HOME/Library/x.log" "R library /Users/$nm/R and /home/$nm/x"; do
      out="$(scrub "$form")"
      case "$out" in *"$nm"*) echo "LEFT scrub: $out" ;; esac
      out="$(names_out "$form")"
      case "$form" in */Users/*" /home/"*) ;; *) case "$out" in *"$nm"*) echo "LEFT names_out: $out" ;; esac ;; esac
      LOG_FILE="$W/log.txt"; printf '%s\n' "$form" > "$LOG_FILE"
      upload_log; case "$(cat "$W/posted.txt")" in *"$nm"*) echo "LEFT upload_log: $(cat "$W/posted.txt")" ;; esac
    done ) 2>&1
}
for nm in "段启淳" "王芳" "Jürg" "annabel"; do
  res="$(run_case "$nm")"
  check "every sender removes the name ${#nm} letters: $nm" '[ -z "$res" ] || { echo "$res"; false; }'
done

# a short English name is left inside ordinary words (shorter ones would hit ordinary words)
res="$( id() { echo bob; }; hostname() { echo pc; }; HOME=/Users/bob; . "$W/scrub.sh"; scrub "bobsled ran" )"
check "a 3-letter English name is left in ordinary words" '[ "$res" = "bobsled ran" ]'

# an empty log says so; a log with bytes that are not valid text still arrives whole
(
  id() { echo annabel; }; hostname() { echo pc; }; HOME=/Users/annabel
  . "$W/scrub.sh"; . "$W/upload.sh"
  have() { command -v "$1" >/dev/null 2>&1; }; log_platform() { echo mac; }; say() { :; }; report_file() { echo x; }
  log_box_post() { cat > "$W/posted.txt"; echo ID1; }
  COURSE_DIR="$W/none"; SETUP_VERSION=t
  LOG_FILE="$W/empty.log"; : > "$LOG_FILE"; upload_log; cp "$W/posted.txt" "$W/posted-empty.txt"
  LOG_FILE="$W/bytes.log"; printf 'first line\n\xff\xfe broken bytes /Users/annabel/x\nlast line\n' > "$LOG_FILE"
  LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 upload_log; cp "$W/posted.txt" "$W/posted-bytes.txt"
)
# d-27d232: a sed that stops at a byte it cannot read, as macOS sed does in the student's language setting, even if
# LC_ALL=C were not honoured (a stand-in: prints what came before the byte, then fails): the log must still arrive whole
(
  id() { echo annabel; }; hostname() { echo pc; }; HOME=/Users/annabel
  . "$W/scrub.sh"; . "$W/upload.sh"
  # its "illegal byte sequence" goes to a file, not the screen (it looked like a real error, d-f379d7); the check
  # below proves from that file that the stop really happened
  sed() { local in; in="$(cat)"; case "$in" in *$'\xff'*) printf '%s' "${in%%$'\xff'*}"; echo "sed: RE error: illegal byte sequence" >> "$W/sed-stopped.txt"; return 1 ;; esac
          printf '%s' "$in" | command sed "$@"; }
  have() { command -v "$1" >/dev/null 2>&1; }; log_platform() { echo mac; }; say() { :; }; report_file() { echo x; }
  log_box_post() { cat > "$W/posted.txt"; echo ID1; }
  COURSE_DIR="$W/none"; SETUP_VERSION=t
  LOG_FILE="$W/bytes2.log"; printf 'first line\n\xff\xfe broken bytes /Users/annabel/x me@example.org\nlast line\n' > "$LOG_FILE"
  upload_log; cp "$W/posted.txt" "$W/posted-bsd.txt"
)
check "the stand-in sed really stopped (the second pass ran)" '[ -s "$W/sed-stopped.txt" ]'
check "a sed that stops at broken bytes: the log still arrives whole, names and e-mail out" 'grep -q "last line" "$W/posted-bsd.txt" && ! grep -q "/Users/annabel" "$W/posted-bsd.txt" && ! grep -q "me@example.org" "$W/posted-bsd.txt"'
# the same for the one-line installer's report (install.sh scrub_i)
sed -n '/scrub_i() {/,/printf .%s. "\$o"; }/p' "$ROOT/install.sh" | sed 's/^ *//' > "$W/scrub_i.sh"
res="$( . "$W/scrub_i.sh" 2>/dev/null
  sed() { local in; in="$(cat)"; case "$in" in (*$'\xff'*) printf '%s' "${in%%$'\xff'*}"; return 1 ;; esac; printf '%s' "$in" | command sed "$@"; }
  scrub_i "$(printf 'first\n\xff bytes me@example.org /home/zoe/x\nlast line')" 2>/dev/null )"
check "install.sh: a sed that stops at broken bytes: the report still arrives whole, e-mail and folder out" 'case "$res" in *"last line"*) ! printf "%s" "$res" | grep -q "me@example.org\|/home/zoe" ;; *) false ;; esac'
# a Cloudflare account ID (in the course settings' Workers AI address, so in an OpenCode error line) is never sent
# (d-97f294): the setup's scrub (result lines and the report upload) and the installer's scrub_i
acct=0123456789abcdef0123456789abcdef
line="Error: https://api.cloudflare.com/client/v4/accounts/$acct/ai/v1/chat/completions failed"
res="$( id() { echo annabel; }; hostname() { echo pc; }; HOME=/Users/annabel; . "$W/scrub.sh"; scrub "$line" )"
check "scrub hides a Cloudflare account ID" 'case "$res" in *"$acct"*) false ;; *"accounts/<account>/ai"*) true ;; *) false ;; esac'
res="$( . "$W/scrub_i.sh" 2>/dev/null; scrub_i "$line" )"
check "install.sh scrub_i hides a Cloudflare account ID" 'case "$res" in *"$acct"*) false ;; *"accounts/<account>/ai"*) true ;; *) false ;; esac'
check "json_s reads bytes, not text (LC_ALL=C, as scrub)" 'grep -q "^json_s() { printf .%s. \"\$1\" | LC_ALL=C sed" "$ROOT/setup-mac.sh" && grep -q "| LC_ALL=C tr -d .\\\\000-\\\\037.; }" "$ROOT/setup-mac.sh"'
check "an empty log says it is empty" 'grep -q "the setup log is empty or missing" "$W/posted-empty.txt"'
check "a log with broken bytes arrives whole and without the name" 'grep -q "last line" "$W/posted-bytes.txt" && ! grep -q "/Users/annabel" "$W/posted-bytes.txt"'

echo "names.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
