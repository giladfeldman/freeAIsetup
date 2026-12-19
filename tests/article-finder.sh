#!/bin/bash
# The optional article-finder step under student conditions: a clean Ubuntu, a normal student account with a non-ASCII
# name, OpenCode's free models only, no sign-in anywhere. Installs the AI assistant, uv and article-finder (no R,
# Quarto or other parts), runs the course check, then asks OpenCode's free model in plain words for articles.
# Run inside the test image with this folder mounted read-only at /src (tests\run-tests.ps1 -Only articles):
#   AF_TEST_EMAIL  a real contact address for Unpaywall, Crossref and OpenAlex (given at run time, never stored
#                  here); without it the email-dependent cases are reported SKIP, never PASS
# Ends with RESULT pass=N fail=N skip=N; an AI case the free model could not answer (its free limit, a time-out) is
# INCONCLUSIVE, never PASS.
set -u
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
LIB="$HOME/ArticleLibrary"

echo "=== 1. setup: the AI assistant and article-finder only (--yes = the recommended answers)"
bash setup-mac.sh --yes --no-gui --skip-ai --components=articles > /tmp/setup.txt 2>&1; rc=$?
echo "setup exit $rc"; grep -E "article-finder|6b/9|checksum" /tmp/setup.txt
chk "setup exit 0" '[ "$rc" = 0 ]' "$(tail -5 /tmp/setup.txt)"
chk "checksum checked before install" 'grep -q "checksum matches the published one" /tmp/setup.txt'
chk "installed for OpenCode, with the installer's marker" '[ -f "$OC_SKILL/SKILL.md" ] && [ -f "$OC_SKILL/.article-finder-install" ]'
chk "SKILL_DIR line names the installed folder" 'grep -qxF "SKILL_DIR: $OC_SKILL" "$OC_SKILL/SKILL.md"'
chk "not put into Claude Code or Codex folders (not chosen)" '[ ! -e "$HOME/.claude/skills/article-finder" ] && [ ! -e "$HOME/.agents/skills/article-finder" ]'
S="${XDG_DATA_HOME:-$HOME/.local/share}/metascience"
chk "recorded for the uninstall" 'grep -qF "$(printf "articles\tdir\t%s" "$OC_SKILL")" "$S/installed.tsv"'
chk "parts saved with article-finder" 'grep -qw articles "$S/parts.txt"'
chk "check row: article-finder OK" 'grep -Eq "^ *OK +article-finder " /tmp/setup.txt' "$(grep article-finder /tmp/setup.txt | tail -2)"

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
ask() { # $1 = label, $2 = request; the free model's answer goes to /out/<label>.txt (or /tmp)
  local o="${OUT:-/tmp}/oc-$1.txt"
  ( cd "$COURSE" && timeout 420 opencode run "$2" ) > "$o" 2>&1; local r=$?
  echo "--- $1 (exit $r), last lines:"; tail -c 1200 "$o"; echo
  if grep -qi "free usage limit\|rate limit\|usage limit reached" "$o" || [ "$r" = 124 ]; then return 2; fi
  return 0
}
OUT=/out; [ -d /out ] && [ -w /out ] || OUT=/tmp

echo "=== 3. no email set yet: the course check says the AI will ask; a request makes the AI ask for it"
python3 lib/course_setup.py check --course "$COURSE" --skip-ai --parts articles --log /tmp/check-noemail.log > /tmp/check-noemail.txt 2>&1
chk "check without email: OK, says it asks for the email" 'grep -Eq "^ *OK +article-finder +installed; the first time you use it" /tmp/check-noemail.txt' "$(grep article-finder /tmp/check-noemail.txt)"
before=$(pdfs)
if ask noemail "Use the article-finder skill to download the PDF of DOI 10.1371/journal.pmed.0020124."; then
  if grep -qi "email" "$OUT/oc-noemail.txt" && [ "$(pdfs)" = "$before" ]; then ok "AI without email: asks for an email address, no file"
  else bad "AI without email: asks for an email address, no file" "see $OUT/oc-noemail.txt"; fi
else inc "AI without email" "free model limit or time-out"; fi

if [ -z "${AF_TEST_EMAIL:-}" ]; then
  skp "email cases (check download, four requests, negative control)" "AF_TEST_EMAIL not given"
else
  echo "=== 4. the student gives the email (as the AI asks them to): the check now downloads the test article"
  uv run --quiet "$FIND" --set-email "$AF_TEST_EMAIL" > /dev/null 2>&1
  python3 lib/course_setup.py check --course "$COURSE" --skip-ai --parts articles --log /tmp/check.log > /tmp/check.txt 2>&1
  chk "check with email: found the open-access test article" 'grep -Eq "^ *OK +article-finder +found an open-access test article" /tmp/check.txt' "$(grep article-finder /tmp/check.txt)"
  chk "check: test file kept inside the check folder, not the student's library" '[ -n "$(find "$COURSE/check/out/article-finder-test" -name "*.pdf" 2>/dev/null)" ] && [ "$(pdfs)" = 0 ]'

  echo "=== 5. OpenCode free model, plain requests (the same four as article-finder's own test table)"
  has_doi() { find "$LIB" -type f -name '*.pdf' 2>/dev/null | grep -qi "$1"; }
  if ask explicit "Use the article-finder skill to download the PDF of DOI 10.1371/journal.pmed.0020124."; then
    if [ "$(pdfs)" -ge 1 ]; then ok "explicit: PDF saved in ArticleLibrary"; else bad "explicit: PDF saved in ArticleLibrary" "see $OUT/oc-explicit.txt"; fi
  else inc "explicit" "free model limit or time-out"; fi
  n=$(pdfs)
  if ask natural1 "Can you get me the full-text PDF of the paper with DOI 10.1371/journal.pbio.1002165?"; then
    if [ "$(pdfs)" -gt "$n" ]; then ok "natural1: PDF saved in ArticleLibrary"; else bad "natural1: PDF saved in ArticleLibrary" "see $OUT/oc-natural1.txt"; fi
  else inc "natural1" "free model limit or time-out"; fi
  n=$(pdfs)
  if ask natural2 "I need the article 10.1186/s13643-015-0118-x as a PDF for my literature review, please fetch it."; then
    if [ "$(pdfs)" = "$n" ]; then ok "natural2 (a DOI with a typo): no file saved"; else bad "natural2: no file saved" "see $OUT/oc-natural2.txt"; fi
  else inc "natural2" "free model limit or time-out"; fi
  n=$(pdfs)
  if ask closed "Please download the PDF of 10.1007/s12144-024-05702-5"; then
    if [ "$(pdfs)" = "$n" ]; then ok "closed access: no file saved"; else bad "closed access: no file saved" "see $OUT/oc-closed.txt"; fi
  else inc "closed" "free model limit or time-out"; fi

  echo "=== 6. negative control: the same request with the skill moved away gets no verified file in ArticleLibrary"
  mkdir -p /tmp/af-aside && mv "$OC_SKILL" /tmp/af-aside/
  rm -rf "$LIB"; n=0
  if ask control "Use the article-finder skill to download the PDF of DOI 10.1371/journal.pmed.0020124."; then
    if [ "$(pdfs)" = 0 ]; then ok "control: without the skill, nothing lands in ArticleLibrary"
    else bad "control: without the skill, nothing lands in ArticleLibrary" "see $OUT/oc-control.txt"; fi
  else inc "control" "free model limit or time-out"; fi
  mv /tmp/af-aside/article-finder "$OC_SKILL"
fi

echo "=== 7. uninstall article-finder: the skill and its settings go, the student's articles stay"
mkdir -p "$LIB"; echo keep > "$LIB/mine.txt"
bash setup-mac.sh --uninstall --parts=articles --yes > /tmp/un.txt 2>&1; rc=$?
chk "uninstall exit 0" '[ "$rc" = 0 ]' "$(tail -5 /tmp/un.txt)"
chk "uninstall: skill folder gone" '[ ! -e "$OC_SKILL" ]'
chk "uninstall: its settings (email) gone" '[ ! -e "${XDG_CONFIG_HOME:-$HOME/.config}/article-finder" ]'
chk "uninstall: ArticleLibrary kept" '[ -f "$LIB/mine.txt" ]'
chk "uninstall: OpenCode itself kept" 'command -v opencode >/dev/null'
chk "uninstall: parts no longer list it" '! grep -qw articles "$S/parts.txt"'

echo "RESULT pass=$pass fail=$failn skip=$skipn inconclusive=$inconc"
[ "$failn" = 0 ]
