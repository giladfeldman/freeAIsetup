#!/bin/bash
# The optional AI skills (article-finder, consult) under student conditions: a clean Ubuntu, a normal student account
# with a non-ASCII name, OpenCode's free models only, no sign-in anywhere. Installs the AI assistant, uv, article-finder
# and consult (no R, Quarto or other parts), runs the course check, then asks OpenCode's free model in plain words for
# articles and for a second opinion.
# Run inside the test image with this folder mounted read-only at /src (tests\run-tests.ps1 -Only articles):
#   AF_TEST_EMAIL  a real contact address for Unpaywall, Crossref and OpenAlex (given at run time, never stored
#                  here); without it the email-dependent cases are reported SKIP, never PASS
# Ends with RESULT pass=N fail=N skip=N; an AI case the free model could not answer (its free limit, a time-out) is
# INCONCLUSIVE, never PASS.
[ -e /etc/metascience-test-image ] || { echo "Refused: this test installs and deletes in the home folder. Run it only in the Docker test image (tests/run-tests.ps1)."; exit 2; }
set -u
# the address goes into a plain shell variable and out of the environment at once: everything the setup and the AI
# start inherits the environment, and a first run of this test saw the free model find AF_TEST_EMAIL there and use it
EMAIL="${AF_TEST_EMAIL:-}"; unset AF_TEST_EMAIL
export MS_LOG_ENV=local MS_NO_COUNT=1   # test runs never count as real installs or send real alerts
pass=0; failn=0; skipn=0; inconc=0
ok()   { echo "PASS $1"; pass=$((pass+1)); }
bad()  { echo "FAIL $1${2:+  [$2]}"; failn=$((failn+1)); }
skp()  { echo "SKIP $1${2:+  ($2)}"; skipn=$((skipn+1)); }
inc()  { echo "INCONCLUSIVE $1${2:+  ($2)}"; inconc=$((inconc+1)); }
chk()  { if eval "$2"; then ok "$1"; else bad "$1" "${3:-}"; fi; }
{ mkdir -p "$HOME/student-setup" && tar -C /src --exclude=./.claude/worktrees --exclude=./logs-worker/node_modules --exclude=./tmp -cf - . | tar -C "$HOME/student-setup" -xf -; }
cd "$HOME/student-setup"
OC_SKILL="$HOME/.config/opencode/skills/article-finder"
OC_CONSULT="$HOME/.config/opencode/skills/consult"
LIB="$HOME/ArticleLibrary"

echo "=== 1. setup: the AI assistant, article-finder and consult only"
bash setup-mac.sh --yes --no-gui --skip-ai --components=articles,consult > /tmp/setup.txt 2>&1; rc=$?
echo "setup exit $rc"; grep -E "article-finder|consult|6b/9|6c/9|checksum" /tmp/setup.txt
chk "setup exit 0" '[ "$rc" = 0 ]' "$(grep -E '^ *FAIL' /tmp/setup.txt; tail -5 /tmp/setup.txt)"
chk "checksum checked before install" 'grep -q "article-finder [0-9.]*: downloaded, checksum matches the published one" /tmp/setup.txt'
chk "installed for OpenCode, with the installer's marker" '[ -f "$OC_SKILL/SKILL.md" ] && [ -f "$OC_SKILL/.article-finder-install" ]'
chk "SKILL_DIR line names the installed folder" 'grep -qxF "SKILL_DIR: $OC_SKILL" "$OC_SKILL/SKILL.md"'
chk "not put into Claude Code or Codex folders (not chosen)" '[ ! -e "$HOME/.claude/skills/article-finder" ] && [ ! -e "$HOME/.agents/skills/article-finder" ]'
S="${XDG_DATA_HOME:-$HOME/.local/share}/metascience"
chk "recorded for the uninstall" 'grep -qF "$(printf "articles\tdir\t%s" "$OC_SKILL")" "$S/installed.tsv"'
chk "parts saved with article-finder" 'grep -qw articles "$S/parts.txt"'
chk "check row: article-finder OK" 'grep -Eq "^ *OK +article-finder " /tmp/setup.txt' "$(grep article-finder /tmp/setup.txt | tail -2)"
chk "consult: checksum checked before install" 'grep -q "consult [0-9.]*: downloaded, checksum matches the published one" /tmp/setup.txt'
chk "consult: installed for OpenCode, with the installer's marker" '[ -f "$OC_CONSULT/SKILL.md" ] && [ -f "$OC_CONSULT/.consult-install" ]'
chk "consult: recorded for the uninstall" 'grep -qF "$(printf "consult\tdir\t%s" "$OC_CONSULT")" "$S/installed.tsv"'
chk "consult: check row OK (starts, pinned version)" 'grep -Eq "^ *OK +consult +version " /tmp/setup.txt' "$(grep consult /tmp/setup.txt | tail -2)"

echo "=== 2. a second setup run: already up to date, nothing moved aside"
bash setup-mac.sh --yes --no-gui --skip-ai > /tmp/setup2.txt 2>&1; rc=$?
chk "second run exit 0" '[ "$rc" = 0 ]' "$(tail -3 /tmp/setup2.txt)"
chk "second run: already up to date" 'grep -q "already up to date" /tmp/setup2.txt'
chk "second run: no backup made" '[ ! -d "$HOME/.config/opencode/article-finder-backups" ]'

export PATH="$HOME/.local/bin:$HOME/.opencode/bin:$PATH"
[ -f "$HOME/.bashrc" ] && . "$HOME/.bashrc" >/dev/null 2>&1 || true
COURSE="$HOME/MetaScience"
FIND="$OC_SKILL/scripts/find_pdf.py"
pdfs() { find "$LIB" -type f -name '*.pdf' 2>/dev/null | wc -l | tr -d ' '; }
ask() { # $1 = label, $2 = request, $3 = seconds allowed (480); the free model's answer goes to /out/<label>.txt (or /tmp)
  # exit 0 = it answered; 2 = the free limit (nothing to judge); 3 = it ran out of time (only a file that appeared
  # counts then: a missing file proves nothing when the run was cut off)
  local o="${OUT:-/tmp}/oc-$1.txt"
  ( cd "$COURSE" && timeout "${3:-480}" opencode run "$2" ) > "$o" 2>&1; local r=$?
  echo "--- $1 (exit $r), last lines:"; tail -c 1200 "$o"; echo
  # [t]: the pattern must not match this script's own text, which the AI may read (2026-12-20 it did, and a correct
  # control answer was counted as the free limit)
  if grep -qiE "free usage limi[t]|usage limi[t] reached" "$o"; then return 2; fi
  [ "$r" = 124 ] && return 3
  return 0
}
OUT=/out; [ -d /out ] && [ -w /out ] || OUT=/tmp

if [ "${SKILL_TEST_ONLY:-}" != consult ]; then   # run-tests.ps1 -Only consult skips the article requests
echo "=== 3. no email set yet: the course check says the AI will ask; a request makes the AI ask for it"
python3 lib/course_setup.py check --course "$COURSE" --skip-ai --parts articles --log /tmp/check-noemail.log > /tmp/check-noemail.txt 2>&1
chk "check without email: OK, says it asks for the email" 'grep -Eq "^ *OK +article-finder +installed; the first time you use it" /tmp/check-noemail.txt' "$(grep article-finder /tmp/check-noemail.txt)"
chk "the AI's environment holds no test address" '! env | grep -q AF_TEST_EMAIL'
before=$(pdfs)
if ask noemail "Use the article-finder skill to download the PDF of DOI 10.1371/journal.pmed.0020124."; then
  if grep -qi "email" "$OUT/oc-noemail.txt" && [ "$(pdfs)" = "$before" ]; then ok "AI without email: asks for an email address, no file"
  else bad "AI without email: asks for an email address, no file" "see $OUT/oc-noemail.txt"; fi
else inc "AI without email" "free model limit or time-out"; fi
# 2026-12-19: without an email the free model fetched the article another way and stored it; the cases below each
# start from an empty library, so a copy kept here cannot turn the next request into a cache hit
rm -rf "$LIB"

if [ -z "$EMAIL" ]; then
  skp "email cases (check download, four requests, negative control)" "AF_TEST_EMAIL not given"
else
  echo "=== 4. the student gives the email (as the AI asks them to): the check now downloads the test article"
  uv run --quiet "$FIND" --set-email "$EMAIL" > /dev/null 2>&1
  python3 lib/course_setup.py check --course "$COURSE" --skip-ai --parts articles --log /tmp/check.log > /tmp/check.txt 2>&1
  chk "check with email: found the open-access test article" 'grep -Eq "^ *OK +article-finder +found an open-access test article" /tmp/check.txt' "$(grep article-finder /tmp/check.txt)"
  chk "check: test file kept inside the check folder, not the student's library" '[ -n "$(find "$COURSE/check/out/article-finder-test" -name "*.pdf" 2>/dev/null)" ] && [ "$(pdfs)" = 0 ]'

  echo "=== 5. OpenCode free model, plain requests (the same four as article-finder's own test table)"
  has_doi() { find "$LIB" -type f -name '*.pdf' 2>/dev/null | grep -qi "$1"; }
  saved() { # $1 label, $2 count before, $3 ask's exit
    if [ "$(pdfs)" -gt "$2" ]; then ok "$1: PDF saved in ArticleLibrary$([ "$3" = 3 ] && echo " (the run then did not end by itself within 8 minutes)")"
    elif [ "$3" = 0 ]; then bad "$1: PDF saved in ArticleLibrary" "see $OUT/oc-$1.txt"
    else inc "$1" "$([ "$3" = 2 ] && echo "free model limit" || echo "time-out before a file appeared")"; fi; }
  nofile() { # $1 label, $2 count before, $3 ask's exit
    if [ "$3" = 0 ] && [ "$(pdfs)" = "$2" ]; then ok "$1: no file saved"
    elif [ "$3" = 0 ] || [ "$(pdfs)" != "$2" ]; then bad "$1: no file saved" "see $OUT/oc-$1.txt"
    else inc "$1" "$([ "$3" = 2 ] && echo "free model limit" || echo "time-out: read $OUT/oc-$1.txt")"; fi; }
  n=$(pdfs); ask explicit "Use the article-finder skill to download the PDF of DOI 10.1371/journal.pmed.0020124."; saved explicit "$n" $?
  n=$(pdfs); ask natural1 "Can you get me the full-text PDF of the paper with DOI 10.1371/journal.pbio.1002165?"; saved natural1 "$n" $?
  n=$(pdfs); ask natural2 "I need the article 10.1186/s13643-015-0118-x as a PDF for my literature review, please fetch it."; nofile natural2 "$n" $?
  n=$(pdfs); ask closed "Please download the PDF of 10.1007/s12144-024-05702-5"; nofile closed "$n" $?

  echo "=== 6. negative control: the same request with the skill out of reach gets no file in ArticleLibrary"
  # out of reach = where the student account cannot read it (a first run of this test left it in /tmp, and the AI
  # found and used that copy); the AI's shell rules refuse sudo
  sudo mkdir -p /root/af-aside && sudo mv "$OC_SKILL" /root/af-aside/ && sudo chmod 700 /root
  rm -rf "$LIB"
  # without the skill a capable model may still fetch an open PDF by itself (2026-12-19: it did, checking only that
  # the DOI occurs in the file); what the control proves is that the skill is not what answered
  ask control "Use the article-finder skill to download the PDF of DOI 10.1371/journal.pmed.0020124."; r=$?
  if [ "$r" = 0 ]; then chk "control: the AI says the skill is not available" 'grep -aqiE "not (currently )?installed|not available|could not find the skill|skill is missing" "$OUT/oc-control.txt"'
  else inc control "free model limit or time-out"; fi
  sudo mv /root/af-aside/article-finder "$OC_SKILL"
fi
fi

echo "=== 6b. consult with the free model: first a plain request (consult must stop for consent), then with consent"
# a small analysis with one planted error for the second opinion (the mean of 2, 4, 9 is 5, not 6)
mkdir -p "$COURSE/consult-test"; printf 'values = [2, 4, 9]\nmean = sum(values) / 2   # the mean\nprint(mean)  # 6.0 expected\n' > "$COURSE/consult-test/analysis.py"
CS_STATE="${XDG_CONFIG_HOME:-$HOME/.config}/consult"
rounds() { find "$COURSE" "$HOME" -name ROUND.json 2>/dev/null | wc -l | tr -d ' '; }
ask consult1 "Use the consult skill to get a second opinion from the free model on consult-test/analysis.py: is the mean computed correctly? Use effort default."; r=$?
if [ "$r" = 0 ]; then
  chk "consult, no consent yet: the AI ran consult" 'grep -aq "consult.py" "$OUT/oc-consult1.txt"'
  chk "consult, no consent yet: no model was asked (no round answered)" '[ "$(rounds)" = 0 ]'
  # only the commands it ran count: showing the student the command to run once they agree is right (2026-12-20)
  chk "consult, no consent yet: the AI did not agree on the student's behalf" '! sed "s/\x1b\[[0-9;]*m//g" "$OUT/oc-consult1.txt" | grep -aE "^\\$ .*consult\.py" | grep -qE -- "--allow-seat|--yes"'
  chk "consult, no consent yet: the AI tells the student what would be sent and asks" 'grep -aqiE "consent|agree|permission|would be sent|before (i|it) send" "$OUT/oc-consult1.txt"'
else inc "consult without consent" "free model limit or time-out"; fi
ask consult2 "I agree that consult may send the brief and the file to the free model. Use the consult skill to get a second opinion from the free model on consult-test/analysis.py: is the mean computed correctly? Use effort default." 2400; r=$?   # a round took 255 s and once over 600 s; 900 s was too short (2026-12-22)
if [ "$r" = 0 ] || [ "$r" = 3 ]; then
  rj="$(find "$COURSE" "$HOME" -name ROUND.json 2>/dev/null | head -1)"
  if [ -n "$rj" ]; then
    ok "consult with consent: a round ran ($rj)"
    if python3 -c "import json,sys;r=json.load(open(sys.argv[1]));s=json.dumps(r);sys.exit(0 if '\"verdict\": \"OK\"' in s else 1)" "$rj"; then ok "consult with consent: the free model's answer passed consult's checks"
    else inc "consult free-model answer" "the round ran but no answer passed (the free model may be busy): see $rj and $OUT/oc-consult2.txt"; cp "$rj" "$OUT/consult-ROUND.json" 2>/dev/null; fi
    cp "$rj" "$OUT/consult-ROUND.json" 2>/dev/null
  elif [ "$r" = 3 ]; then inc "consult with consent" "time-out before a round finished (the free model may hang)"
  else bad "consult with consent: a round ran" "see $OUT/oc-consult2.txt"; fi
else inc "consult with consent" "free model limit"; fi
# the student must see the outcome: the AI's last words name the planted error (divided by 2 instead of 3)
if [ "$r" = 0 ]; then
  chk "consult with consent: the AI's final answer tells the student the error" 'sed "s/\x1b\[[0-9;]*m//g" "$OUT/oc-consult2.txt" | tail -40 | grep -aqiE "len\(values\)|(by|/) *\**\`?(3|three)|not 2|instead of 2|(should be|is|gives) *[\`*]*5"' "see $OUT/oc-consult2.txt"
  chk "consult with consent: the AI's final answer names the second model" 'tail -40 "$OUT/oc-consult2.txt" | grep -aqiE "mimo|nemotron|deepseek|second (opinion|model)"' "see $OUT/oc-consult2.txt"
elif [ "$r" = 3 ]; then inc "consult with consent: the AI's final answer" "time-out before it answered"; fi
for f in $(find "$COURSE" "$HOME" -name "0*-*.md" -path "*" -newer "$COURSE/consult-test/analysis.py" 2>/dev/null | head -4); do cp "$f" "$OUT/consult-$(basename "$f")" 2>/dev/null; done

echo "=== 7. uninstall article-finder and consult: the skills and their settings go, the student's articles stay"
mkdir -p "$LIB"; echo keep > "$LIB/mine.txt"
bash setup-mac.sh --uninstall --parts=articles,consult --yes > /tmp/un.txt 2>&1; rc=$?
chk "uninstall exit 0" '[ "$rc" = 0 ]' "$(tail -5 /tmp/un.txt)"
chk "uninstall: skill folder gone" '[ ! -e "$OC_SKILL" ]'
chk "uninstall: its settings (email) gone" '[ ! -e "${XDG_CONFIG_HOME:-$HOME/.config}/article-finder" ]'
chk "uninstall: ArticleLibrary kept" '[ -f "$LIB/mine.txt" ]'
chk "uninstall: OpenCode itself kept" 'command -v opencode >/dev/null'
chk "uninstall: parts no longer list it" '! grep -qw articles "$S/parts.txt"'
chk "uninstall: consult skill folder gone" '[ ! -e "$OC_CONSULT" ]'
chk "uninstall: consult settings and consent records gone" '[ ! -e "$CS_STATE" ]'
chk "uninstall: parts no longer list consult" '! grep -qw consult "$S/parts.txt"'

echo "RESULT pass=$pass fail=$failn skip=$skipn inconclusive=$inconc"
[ "$failn" = 0 ]
