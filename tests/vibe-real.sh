#!/bin/bash
# Mistral Vibe for real on a clean Ubuntu: the setup installs it with uv, it starts, and the uninstall takes it out again
# (its command, its folder, its settings), with the course kept. No Mistral account: signing in needs a student, so this
# proves the install and the removal, not the AI. Run in the Docker test image: tests/run-tests.ps1 -Only vibe
[ -e /etc/metascience-test-image ] || { echo "Refused: this test installs and deletes in the home folder. Run it only in the Docker test image (tests/run-tests.ps1)."; exit 2; }
set -u
export MS_LOG_ENV=local MS_NO_COUNT=1
pass=0; failn=0; check() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; failn=$((failn+1)); fi; }
{ mkdir -p "$HOME/student-setup" && tar -C /src --exclude=./.claude/worktrees --exclude=./logs-worker/node_modules --exclude=./tmp -cf - . | tar -C "$HOME/student-setup" -xf -; }
cd "$HOME/student-setup" || exit 1
rec="$HOME/.local/share/MetaScience/installed.tsv"
bash setup-mac.sh --yes --no-gui --skip-ai --components=vibe > /tmp/s.txt 2>&1; echo "SETUP_EXIT=$?"; grep -i "vibe\|FAIL\|WARN" /tmp/s.txt
[ -f "$rec" ] || rec="$(find "$HOME" -name installed.tsv -not -path '*/student-setup/*' 2>/dev/null | head -1)"
export PATH="$HOME/.local/bin:$PATH"; V="$HOME/.local/bin/vibe"
check "the setup says Mistral Vibe is installed" 'grep -Eq "OK +Mistral Vibe +[(]installed" /tmp/s.txt'
check "vibe answers with the pinned version" '[ "$("$V" --version 2>/dev/null)" = "vibe 3.2.7" ]'
check "the course check has a row for vibe" 'grep -Eq "OK +vibe " /tmp/s.txt'
check "recorded: its folder, three commands and its settings" '[ "$(grep -c "^vibe" "$rec")" = 5 ]'
grep "^vibe" "$rec"
bash setup-mac.sh --yes --no-gui --skip-ai --components=vibe > /tmp/s2.txt 2>&1; check "a second run keeps it as it is" 'grep -Eq "OK +Mistral Vibe +[(]already installed" /tmp/s2.txt'
mkdir -p "$HOME/.vibe"; echo 'MISTRAL_API_KEY=made-up-not-a-key' > "$HOME/.vibe/.env"
tools="$(uv tool dir)"
start=$(date +%s); bash setup-mac.sh --uninstall --components=vibe --yes > /tmp/u.txt 2>&1; echo "UNINSTALL_EXIT=$? seconds=$(( $(date +%s) - start ))"; cat /tmp/u.txt
# on an overloaded computer Vibe can pass its own 30-second limit twice (2026-12-23: 27 to 33 s there): then the student is
# told where to delete the sign-in, and the log must say it was that limit and nothing else
if grep -q "Mistral Vibe.*signed out" /tmp/u.txt; then check "uninstall: signed out by Vibe's own command" true
else echo "NOTE the sign-out was NOT proven in this run: this computer is too slow now; run it again"
  check "uninstall: the sign-out failed only by Vibe's own time limit, and the student is told what to do" 'grep -q "could not sign out by itself" /tmp/u.txt && grep -q "timed out" "$(sed -n "s/.*(log: \(.*uninstall.*[.]log\)).*/\1/p" /tmp/u.txt | head -1)"'; fi
check "uninstall: Vibe is no longer on the list of installed parts" '! grep -q "^vibe" "$rec"'
check "uninstall: command, folder and settings gone" '[ ! -e "$V" ] && [ ! -e "$HOME/.local/bin/vibe-acp" ] && [ ! -e "$HOME/.local/bin/vibe-app-server" ] && [ ! -e "$tools/mistral-vibe" ] && [ ! -e "$HOME/.vibe" ]'
check "uninstall: uv and the course folder stay" 'command -v uv >/dev/null && [ -d "$HOME/MetaScience" ]'
check "uninstall: nothing of Vibe is still running" '! ps ax -o args= | grep -v grep | grep -q "mistral-vibe\|vibe-app-server"'
bash setup-mac.sh --yes --no-gui --skip-ai > /tmp/s3.txt 2>&1; check "the next run does not bring it back" '[ ! -e "$V" ]'
echo "RESULT pass=$pass fail=$failn"; [ "$failn" = 0 ]
