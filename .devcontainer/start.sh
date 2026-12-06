#!/bin/bash
# Runs every time the Codespace starts: OpenCode and RStudio as browser tabs first, then the course-pack update
# check in the background, so a slow or stuck update can never stop the programs from starting.
# Everything is logged to /tmp/start.log.
#
# Every program is started with setsid -f (its own session): the Codespace ends whatever this script started
# when the script exits. OpenCode web vanished that way on the first start of a new Codespace (2026-11-10:
# "opencode web started" in the log, no process, empty log); RStudio survived only because it detaches itself.
exec >>"${MS_START_LOG:-/tmp/start.log}" 2>&1
echo "== start.sh $(date -u +%FT%TZ)"
HERE="$(cd "$(dirname "$0")" && pwd)"
# A Codespace keeps the copy of this repository from the day it was made, so fixes to the start page and to this
# script released later never reached it (d-c09bc7). Each start brings that copy up to date first: only a
# fast-forward, only when nothing tracked was changed here (the student's work lives in the course folder, not here),
# at most 20 s, and then the new start.sh runs once. Changes to devcontainer.json (tools, add-ons) still need a new
# Codespace; the course pack itself is updated by update.sh below.
REPO="$(cd "$HERE/.." && pwd)"
# Files GitHub itself rewrites while building a Codespace are put back first: the build drops the last line break
# of devcontainer-lock.json, which read as "changed here" and stopped every update (real Codespace 2026-12-06).
# Students never edit these files, so nothing of theirs is lost.
for f in .devcontainer/devcontainer-lock.json; do
  git -C "$REPO" checkout -- "$f" 2>/dev/null
done
if [ -z "${MS_START_UPDATED:-}" ] && command -v git >/dev/null && git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 \
   && git -C "$REPO" diff --quiet HEAD -- 2>/dev/null; then
  before="$(git -C "$REPO" rev-parse HEAD)"
  timeout 20 git -C "$REPO" pull --ff-only --quiet 2>&1 | tail -3
  after="$(git -C "$REPO" rev-parse HEAD)"
  if [ "$before" != "$after" ]; then
    echo "this Codespace's copy of the setup updated ($before -> $after); running the new start.sh"
    MS_START_UPDATED=1 exec bash "$HERE/start.sh"
  fi
  echo "this Codespace's copy of the setup is current ($after)"
elif [ -z "${MS_START_UPDATED:-}" ]; then
  echo "this Codespace's copy of the setup was not updated (no git, or files in it were changed here)"
fi
# ~/.opencode/bin: where the setup puts OpenCode 2 (the only place its own updater recognises); start.sh reads no
# shell start-up file, so the setup's PATH line does not reach it
export PATH="$HOME/.opencode/bin:$HOME/.local/bin:$PATH"
COURSE="${METASCIENCE_DIR:-/workspaces/MetaScience}"
PACK="${XDG_DATA_HOME:-$HOME/.local/share}/metascience/pack"
mkdir -p "$COURSE"
# The start page's "setup still running" notice (create.sh) must not outlive the setup: a Codespace stopped during
# its first setup does not run create.sh again, so a marker without a live setup is removed here.
SETUP_MARK="$HOME/.local/state/metascience/setup-running"
if [ -f "$SETUP_MARK" ] && ! pgrep -f "setup-mac.sh|devcontainer/create.sh" >/dev/null; then
  rm -f "$SETUP_MARK"; echo "removed a setup marker without a running setup"
fi
# The start page (port 4000): big buttons for tablets, the AI status, OpenRouter sign-in. The Codespace offers it in
# a box with an "Open in Browser" button (devcontainer.json: notify); a tap opens it in its own tab.
if ! pgrep -f "startpage/server.py" >/dev/null; then
  setsid -f python3 "$HERE/startpage/server.py" > /tmp/startpage.log 2>&1
  echo "start page started on 4000"
fi
# RStudio Server (the rocker feature installs it; single user, no password inside the private Codespace).
# Behind the Codespaces proxy RStudio's sign-in redirect points at localhost:8787, so RStudio listens on 8788
# and a small relay on 8787 (rstudio-nginx.conf) makes its redirects relative. No nginx: RStudio on 8787 directly.
if command -v rserver >/dev/null && ! pgrep -x rserver >/dev/null; then
  if command -v nginx >/dev/null; then
    setsid -f rserver --www-port=8788 --www-address=127.0.0.1 > /tmp/rstudio.log 2>&1
    pgrep -f "nginx -c $HERE/rstudio-nginx.conf" >/dev/null || setsid -f nginx -c "$HERE/rstudio-nginx.conf" -e /tmp/rstudio-nginx-error.log
    echo "rserver started on 8788 behind the relay on 8787"
  else
    setsid -f rserver > /tmp/rstudio.log 2>&1
    echo "rserver started on 8787 (no relay: nginx missing)"
  fi
else
  echo "rserver: $(command -v rserver || echo 'not installed'), already running: $(pgrep -x rserver | tr '\n' ' ')"
fi
# A Codespace made before 2026-11-30 has OpenCode 1.x, which no longer gets the free models. Its course-pack update
# (which installs OpenCode 2) would wait for ever, because the OpenCode and RStudio this script starts count as
# "open". So with an OpenCode older than 2 the update runs first, in the foreground (the start page is already up),
# at most 20 minutes, and OpenCode starts after it.
oc_major="$(opencode --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 | cut -d. -f1)"
UPDATED_FIRST=0
if command -v opencode >/dev/null && [ "${oc_major:-0}" -lt 2 ] && [ -x "$PACK/update/update.sh" ]; then
  echo "OpenCode $(opencode --version 2>/dev/null | head -1) is older than 2: updating the course pack before starting it"
  pkill -f "^opencode (web|serve)" 2>/dev/null
  MS_START_UPGRADE=1 timeout 1200 bash "$PACK/update/update.sh" --auto > /tmp/update.log 2>&1
  echo "update finished ($?): OpenCode now $(opencode --version 2>/dev/null | head -1)"; hash -r; UPDATED_FIRST=1
  # The update does nothing when this Codespace already has the newest course pack (it says "up to date"), so a pack
  # that arrived without its setup finishing left OpenCode 1.x for ever (d-1a4dcf). Then the pack's own setup runs
  # once more, directly; it replaces an older OpenCode.
  oc_major="$(opencode --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 | cut -d. -f1)"
  if [ "${oc_major:-0}" -lt 2 ] && [ -f "$PACK/setup-mac.sh" ]; then
    echo "OpenCode is still older than 2 after the update: running the course setup directly"
    MS_UPDATE_BY_HAND=1 timeout 1500 bash "$PACK/setup-mac.sh" --yes --from-update >> /tmp/update.log 2>&1
    echo "setup finished ($?): OpenCode now $(opencode --version 2>/dev/null | head -1)"; hash -r
  fi
fi
# Still too old: the start page says so (it would otherwise offer an OpenCode without free models as "ready")
TOO_OLD="$HOME/.local/state/metascience/opencode-too-old"
oc_now="$(opencode --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
if command -v opencode >/dev/null && [ "${oc_now%%.*}" -lt 2 ] 2>/dev/null; then
  mkdir -p "$(dirname "$TOO_OLD")"; echo "$oc_now" > "$TOO_OLD"; echo "OpenCode $oc_now is too old: the start page says so"
else
  rm -f "$TOO_OLD"
fi
# OpenCode's web interface (the same assistant as the desktop app), working in the course folder.
# OpenCode 2 has no "opencode web": "opencode serve" runs its server and web page together, and every request needs
# its password. Without one it makes a new password at each start, which would sign the student out at every
# restart, so this Codespace keeps one password in a private file. The start page reads it to open the student's
# browser straight into a chat (server.py: opencode_url); nobody types it.
OC_PASS="$HOME/.local/state/metascience/opencode-password"
if command -v opencode >/dev/null && ! pgrep -f "^opencode serve" >/dev/null; then
  if [ ! -s "$OC_PASS" ]; then
    mkdir -p "$(dirname "$OC_PASS")"
    (umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > "$OC_PASS")
  fi
  (cd "$COURSE" && OPENCODE_PASSWORD="$(cat "$OC_PASS")" setsid -f opencode serve --port 4096 --hostname 0.0.0.0 > /tmp/opencode-web.log 2>&1)
  echo "opencode serve started on 4096"
fi
# Course-pack update check, in the background
if [ -x "$PACK/update/update.sh" ] && [ "$UPDATED_FIRST" = 0 ]; then
  setsid -f bash "$PACK/update/update.sh" --auto > /tmp/update.log 2>&1
  echo "update check started"
fi
# Self-check of what the student opens (the setup's own check tests the command line, not these pages)
sleep 8
for p in 4000 4096 8787; do
  r="$(curl -s -o /dev/null -m 10 -w '%{http_code} %{redirect_url}' "http://127.0.0.1:$p/")"
  echo "port $p: ${r:-no answer}"
done
exit 0
