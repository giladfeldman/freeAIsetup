#!/usr/bin/env bash
# A Codespace made before a release gets the release's start-page and start.sh fixes at its next start (d-c09bc7).
# A local stand-in for GitHub (a bare git repository) and a Codespace copy cloned from it; programs the start script
# would launch are stand-ins, so nothing is started and no network is used.
#   bash tests/codespace-update.sh
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
check() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }
mkdir -p "$T/stubs" "$T/home" "$T/course"
for s in setsid sleep; do printf '#!/bin/bash\nexit 0\n' > "$T/stubs/$s"; done
printf '#!/bin/bash\nexit 0\n' > "$T/stubs/pgrep"                        # "already running": nothing is started
printf '#!/bin/bash\necho 000\n' > "$T/stubs/curl"
chmod +x "$T/stubs/"*
g() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@" >/dev/null 2>&1; }

g init --bare "$T/origin.git"
g clone "$T/origin.git" "$T/seed"; mkdir -p "$T/seed/.devcontainer"; cp "$ROOT/.devcontainer/start.sh" "$T/seed/.devcontainer/"
cp "$ROOT/.devcontainer/devcontainer-lock.json" "$T/seed/.devcontainer/"
echo "readme" > "$T/seed/README.md"; g -C "$T/seed" add -A; g -C "$T/seed" commit -m one; g -C "$T/seed" push origin HEAD:main
g clone "$T/origin.git" "$T/cs"                                          # the Codespace, made on release day
old="$(git -C "$T/cs" rev-parse HEAD)"
# the next release changes start.sh
sed -i 's|^HERE="$(cd "$(dirname "$0")" \&\& pwd)"$|&\necho NEW-START-MARKER|' "$T/seed/.devcontainer/start.sh"
grep -q NEW-START-MARKER "$T/seed/.devcontainer/start.sh" || { echo "FAIL test setup: marker not added"; exit 1; }
g -C "$T/seed" commit -am two; g -C "$T/seed" push origin HEAD:main
new="$(git -C "$T/seed" rev-parse HEAD)"

run() { : > "$T/log"; env -u MS_START_UPDATED PATH="$T/stubs:$PATH" HOME="$T/home" METASCIENCE_DIR="$T/course" XDG_DATA_HOME="$T/home/data" \
          MS_START_LOG="$T/log" bash "$T/cs/.devcontainer/start.sh"; }

# 1. a newer release: the copy is updated and the new start.sh runs, once
run
check "newer release: the Codespace copy is brought up to date" '[ "$(git -C "$T/cs" rev-parse HEAD)" = "$new" ]'
check "newer release: the log says so" 'grep -q "copy of the setup updated ($old -> $new)" "$T/log"'
check "newer release: the new start.sh ran, once" '[ "$(grep -c NEW-START-MARKER "$T/log")" = 1 ] && [ "$(grep -c "^== start.sh" "$T/log")" = 2 ]'
check "newer release: the start continues to the end" 'grep -q "^port 4000" "$T/log"'

# 2. already current: no second run
run
check "already current: start.sh runs once and says the copy is current" '[ "$(grep -c "^== start.sh" "$T/log")" = 1 ] && grep -q "copy of the setup is current" "$T/log"'

# 3. a file in the copy was changed here: nothing is pulled, the change stays
g -C "$T/cs" reset --hard "$old"; echo "my change" >> "$T/cs/README.md"
run
check "changed here: not updated, the change kept" '[ "$(git -C "$T/cs" rev-parse HEAD)" = "$old" ] && grep -q "my change" "$T/cs/README.md" && grep -q "was not updated" "$T/log"'
check "changed here: the start continues to the end" 'grep -q "^port 4000" "$T/log"'

# 3b. a new Codespace: GitHub's build drops the last line break of devcontainer-lock.json (real Codespace 2026-12-06,
#     "was not updated" on every start). The copy is still updated, and the file is GitHub's version again.
g -C "$T/cs" checkout -- README.md; g -C "$T/cs" reset --hard "$old"
printf '%s' "$(cat "$T/cs/.devcontainer/devcontainer-lock.json")" > "$T/cs/.devcontainer/devcontainer-lock.json"
git -C "$T/cs" diff --quiet HEAD -- || lockdirty=1
check "build-rewritten lock file: the test copy really differs before the start" '[ "${lockdirty:-0}" = 1 ]'
run
check "build-rewritten lock file: the copy is still brought up to date" '[ "$(git -C "$T/cs" rev-parse HEAD)" = "$new" ] && grep -q "copy of the setup updated" "$T/log"'
check "build-rewritten lock file: nothing is left changed" 'git -C "$T/cs" diff --quiet HEAD --'
g -C "$T/cs" reset --hard "$old"

# 3c. a Codespace made before this fix (its start.sh does not put the file back): the course-pack update that every start
#     runs puts it back, so that start.sh updates the copy at the next start. Real update/update.sh, no update source.
P="$T/pack"; mkdir -p "$P/update"; cp "$ROOT/update/update.sh" "$P/update/"; echo 1 > "$P/VERSION"
upd() { env HOME="$T/home" MS_UPDATE_SOURCES="http://127.0.0.1:9/release/manifest.json|http://127.0.0.1:9/{P}" \
          MS_UPDATE_NO_SETUP=1 MS_TEST_NO_JOBS=1 CODESPACE_VSCODE_FOLDER="$T/cs" "$@" bash "$P/update/update.sh" --auto >/dev/null 2>&1; }
printf '%s' "$(cat "$T/cs/.devcontainer/devcontainer-lock.json")" > "$T/cs/.devcontainer/devcontainer-lock.json"
upd CODESPACES=
check "pack update on a computer (not a Codespace): the lock file is left as it is" '! git -C "$T/cs" diff --quiet HEAD --'
upd CODESPACES=true
check "pack update in a Codespace: the build-rewritten lock file is put back" 'git -C "$T/cs" diff --quiet HEAD --'
echo "my change" >> "$T/cs/README.md"; upd CODESPACES=true
check "pack update in a Codespace: a student's own change elsewhere is kept" 'grep -q "my change" "$T/cs/README.md"'
g -C "$T/cs" checkout -- README.md

# 4. GitHub cannot be reached: the old copy runs as before
g -C "$T/cs" checkout -- README.md; mv "$T/origin.git" "$T/gone.git"
run
check "offline: the old copy stays and the start continues" '[ "$(git -C "$T/cs" rev-parse HEAD)" = "$old" ] && ! grep -q NEW-START-MARKER "$T/log" && grep -q "^port 4000" "$T/log"'

# 5. a Codespace made before 2026-11-30: OpenCode 1.x in ~/.local/bin, and the setup puts OpenCode 2 in ~/.opencode/bin.
#    The course-pack update (which installs OpenCode 2) runs BEFORE OpenCode starts, told that the OpenCode it would
#    count as "open" was stopped for it; then OpenCode 2 starts from ~/.opencode/bin. Real start.sh of this checkout.
O="$T/old"; mkdir -p "$O/stubs" "$O/home/.local/bin" "$O/home/data/metascience/pack/update" "$O/course" "$O/repo/.devcontainer"
cp "$ROOT/.devcontainer/start.sh" "$O/repo/.devcontainer/"
printf '#!/bin/bash\nexit 0\n' > "$O/stubs/sleep"; printf '#!/bin/bash\necho 000\n' > "$O/stubs/curl"
printf '#!/bin/bash\nexit 1\n' > "$O/stubs/pgrep"                         # nothing running yet
printf '#!/bin/bash\necho "pkill $*" >> "%s/calls"\n' "$O" > "$O/stubs/pkill"
printf '#!/bin/bash\necho "setsid $* (opencode=$(command -v opencode))" >> "%s/calls"\n' "$O" > "$O/stubs/setsid"
printf '#!/bin/bash\necho 1.19.5\n' > "$O/home/.local/bin/opencode"
cat > "$O/home/data/metascience/pack/update/update.sh" <<EOF
#!/bin/bash
echo "update \$* MS_START_UPGRADE=\${MS_START_UPGRADE:-}" >> "$O/calls"
mkdir -p "\$HOME/.opencode/bin"; printf '#!/bin/bash\necho "opencode v2.4.2"\n' > "\$HOME/.opencode/bin/opencode"; chmod +x "\$HOME/.opencode/bin/opencode"
EOF
chmod +x "$O/stubs/"* "$O/home/.local/bin/opencode" "$O/home/data/metascience/pack/update/update.sh"
: > "$O/calls"; : > "$O/log"
env -u MS_START_UPDATED PATH="$O/stubs:$PATH" HOME="$O/home" METASCIENCE_DIR="$O/course" XDG_DATA_HOME="$O/home/data" \
  MS_START_LOG="$O/log" bash "$O/repo/.devcontainer/start.sh"
check "old OpenCode: the old web server is stopped before the update" 'grep -q "^pkill -f ^opencode (web|serve)" "$O/calls"'
check "old OpenCode: the update runs first, in the foreground, told OpenCode was stopped for it" \
  '[ "$(grep -n "^update --auto MS_START_UPGRADE=1" "$O/calls" | cut -d: -f1)" -lt "$(grep -n "opencode serve" "$O/calls" | cut -d: -f1)" ]'
check "old OpenCode: OpenCode 2 from ~/.opencode/bin is the one started" 'grep -q "opencode serve --port 4096.*(opencode=$O/home/.opencode/bin/opencode)" "$O/calls"'
check "old OpenCode: no second background update" '[ "$(grep -c "^update " "$O/calls")" = 1 ] && ! grep -q "setsid -f bash .*update.sh" "$O/calls"'
check "old OpenCode: the log says what happened" 'grep -q "older than 2: updating the course pack" "$O/log" && grep -q "OpenCode now opencode v2.4.2" "$O/log"'
# 6. OpenCode 2 already there: no update in the foreground, the usual background check
: > "$O/calls"; : > "$O/log"
mkdir -p "$O/home/.local/state/metascience"; echo 1.19.5 > "$O/home/.local/state/metascience/opencode-too-old"   # left over
env -u MS_START_UPDATED PATH="$O/stubs:$PATH" HOME="$O/home" METASCIENCE_DIR="$O/course" XDG_DATA_HOME="$O/home/data" \
  MS_START_LOG="$O/log" bash "$O/repo/.devcontainer/start.sh"
check "OpenCode 2: no foreground update, the background check as before" '! grep -q "^update " "$O/calls" && grep -q "setsid -f bash .*update.sh --auto" "$O/calls"'
check "OpenCode 2: a left-over too-old notice is removed" '[ ! -e "$O/home/.local/state/metascience/opencode-too-old" ]'

# 7. stuck on OpenCode 1.x with the newest pack already here (d-1a4dcf): the update finds nothing newer and does
#    nothing, so the pack's setup runs directly, once, and OpenCode 2 starts
P="$T/stuck"; mkdir -p "$P/home/.local/bin" "$P/home/data/metascience/pack/update" "$P/course"
cp -r "$O/stubs" "$P/stubs"; cp "$O/home/.local/bin/opencode" "$P/home/.local/bin/"
sed "s|$O/calls|$P/calls|" "$O/stubs/setsid" > "$P/stubs/setsid"; sed "s|$O/calls|$P/calls|" "$O/stubs/pkill" > "$P/stubs/pkill"
printf '#!/bin/bash\necho "update $* (up to date)" >> "%s/calls"\n' "$P" > "$P/home/data/metascience/pack/update/update.sh"
cat > "$P/home/data/metascience/pack/setup-mac.sh" <<EOF
echo "setup \$* MS_UPDATE_BY_HAND=\${MS_UPDATE_BY_HAND:-}" >> "$P/calls"
[ -n "\${MS_STUCK_FAIL:-}" ] && exit 1
mkdir -p "\$HOME/.opencode/bin"; printf '#!/bin/bash\necho "opencode v2.4.2"\n' > "\$HOME/.opencode/bin/opencode"; chmod +x "\$HOME/.opencode/bin/opencode"
EOF
chmod +x "$P/stubs/"* "$P/home/data/metascience/pack/update/update.sh"
stuck() { : > "$P/calls"; : > "$P/log"; env -u MS_START_UPDATED PATH="$P/stubs:$PATH" HOME="$P/home" METASCIENCE_DIR="$P/course" \
  XDG_DATA_HOME="$P/home/data" MS_START_LOG="$P/log" "$@" bash "$O/repo/.devcontainer/start.sh"; }
stuck env MS_STUCK_FAIL=1
check "stuck, setup fails too: the setup was tried once, directly, after the update" \
  '[ "$(grep -c "^setup --yes --from-update MS_UPDATE_BY_HAND=1" "$P/calls")" = 1 ] && [ "$(grep -n "^update " "$P/calls" | cut -d: -f1)" -lt "$(grep -n "^setup " "$P/calls" | cut -d: -f1)" ]'
check "stuck, setup fails too: the start page gets the too-old notice" 'grep -qx 1.19.5 "$P/home/.local/state/metascience/opencode-too-old"'
check "stuck, setup fails too: the start continues to the end" 'grep -q "^port 4000" "$P/log"'
stuck env
check "stuck: the direct setup brings OpenCode 2, which is the one started" 'grep -q "^setup --yes --from-update" "$P/calls" && grep -q "opencode serve --port 4096.*(opencode=$P/home/.opencode/bin/opencode)" "$P/calls"'
check "stuck: no too-old notice once OpenCode 2 is there" '[ ! -e "$P/home/.local/state/metascience/opencode-too-old" ]'
# the updater lets that one run through: it would otherwise wait for ever for "OpenCode or RStudio is open"
check "updater: MS_START_UPGRADE skips the wait for open programs" 'grep -q "\[ -z \"\${MS_START_UPGRADE:-}\" \] && pgrep -if \"opencode|rstudio\"" "$ROOT/update/update.sh"'

echo "RESULT pass=$pass fail=$fail"
exit $fail
