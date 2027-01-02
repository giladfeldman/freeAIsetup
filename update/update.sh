#!/usr/bin/env bash
# =============================================================================
#  freeAIsetup pack updater (Mac and Linux)
#  Checks the published release, verifies its signature, downloads only the files that changed,
#  keeps the previous version for rollback, then re-runs the setup so new tools get installed.
#  It runs only when the student starts it (bash setup-mac.sh --update), or as a Codespace starts: nothing is scheduled.
#    update.sh            check and update now
#    update.sh --auto     quiet run as a Codespace starts (.devcontainer/start.sh); on a computer (the daily check of
#                         setups before 2026-11-24) it removes that check and stops
#    update.sh --rollback go back to the previous version
#    update.sh --check-only
# =============================================================================
set -u
AUTO=0; ROLLBACK=0; CHECK_ONLY=0
for a in "$@"; do case "$a" in --auto) AUTO=1 ;; --rollback) ROLLBACK=1 ;; --check-only) CHECK_ONLY=1 ;; esac; done
HERE="$(cd "$(dirname "$0")" && pwd)"
PACK="$(dirname "$HERE")"
BASE="$(dirname "$PACK")"
PREV="$BASE/pack-previous"
STATE="$BASE/update-log.txt"
COURSE_DIR="${METASCIENCE_DIR:-$HOME/MetaScience}"
DEFAULT_SOURCES='https://raw.githubusercontent.com/giladfeldman/freeAIsetup/main/release/manifest.json|https://raw.githubusercontent.com/giladfeldman/freeAIsetup/v{V}/{P};https://cdn.jsdelivr.net/gh/giladfeldman/freeAIsetup@main/release/manifest.json|https://cdn.jsdelivr.net/gh/giladfeldman/freeAIsetup@v{V}/{P}'
SOURCES="${MS_UPDATE_SOURCES:-$DEFAULT_SOURCES}"   # (a literal default here would end at the first "}" of {V})

note() { local l; l="$(date '+%Y-%m-%d %H:%M')  $*"; echo "$l" >> "$STATE" 2>/dev/null; [ "$AUTO" = 1 ] || echo "  $*"; }
get() { # url dest [sha256] [tries]: up to 5 tries, as in install.sh (a cut connection stopped the whole update, d-74631c)
  local u n=1 why most="${4:-5}"
  while :; do
    u="$1"; case "$u" in http*) case "$u" in *\?*) u="$u&t=$(date +%s)" ;; *) u="$u?t=$(date +%s)" ;; esac ;; esac
    if why="$(curl -fsSL --connect-timeout 20 -m 60 -y 30 -Y 1 -A "freeAIsetup-updater" -o "$2" "$u" 2>&1)"; then
      if [ -z "${3:-}" ] || [ "$(sha "$2")" = "$3" ]; then return 0; fi
      why="the file does not match its checksum"
    fi
    note "download try $n of $most failed: $1: $why"
    [ "$n" -ge "$most" ] && return 1
    sleep "$n"; n=$((n+1))
  done
}
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
vercmp_gt() { # true if $1 > $2 (dotted numbers)
  [ "$1" = "$2" ] && return 1
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n -k4,4n | tail -1)" = "$1" ]
}
sync_dir() { # copy $1 over $2, removing files that $1 does not have
  mkdir -p "$2"
  (cd "$2" && find . -type f) | while IFS= read -r f; do [ -e "$1/$f" ] || rm -f "$2/$f"; done
  (cd "$1" && find . -type f) | while IFS= read -r f; do [ -d "$2/$f" ] && rm -rf "${2:?}/${f#./}"; done   # a folder where a file belongs
  (cd "$1" && tar -cf - .) | (cd "$2" && tar -xf -) || return 1
  (cd "$1" && find . -type f) | while IFS= read -r f; do cmp -s "$1/$f" "$2/$f" || exit 1; done   # every file arrived
}

if [ "$AUTO" = 1 ] && [ -z "${CODESPACES:-}" ]; then
  # Started by the old daily check: remove it and stop. Nothing is downloaded or installed in the background (owner
  # directive 2026-11-24). On a Mac the job is unloaded last, because unloading it stops this script.
  [ -n "${MS_TEST_NO_JOBS:-}" ] && { note "test mode: the old daily update check was not touched"; exit 0; }   # tests: never this computer's jobs
  if [ "$(uname -s)" = Darwin ]; then
    rm -f "$HOME/Library/LaunchAgents/org.freeaisetup.update.plist"
    note "the old daily update check was removed; updates now run only by hand: bash setup-mac.sh --update"
    launchctl remove org.freeaisetup.update >/dev/null 2>&1
  else
    if cur="$(crontab -l 2>/dev/null)"; then printf '%s\n' "$cur" | grep -v 'freeaisetup-update' | crontab - 2>/dev/null; fi
    note "the old daily update check was removed; updates now run only by hand: bash setup-mac.sh --update"
  fi
  exit 0
fi
# A Codespace made before 2026-12-06 never updated its copy of this repository at start: GitHub's build rewrites
# .devcontainer/devcontainer-lock.json, and that start.sh read the change as the student's own (real Codespace
# 2026-12-06). Putting the file back here, in the course-pack update that every start runs, lets that start.sh update the
# copy at the next start. Students never edit this file.
if [ "$AUTO" = 1 ] && [ -n "${CODESPACES:-}" ]; then
  for d in "${CODESPACE_VSCODE_FOLDER:-}" /workspaces/freeAIsetup; do
    [ -n "$d" ] && [ -f "$d/.devcontainer/devcontainer-lock.json" ] || continue
    git -C "$d" diff --quiet -- .devcontainer/devcontainer-lock.json 2>/dev/null && break
    git -C "$d" checkout -- .devcontainer/devcontainer-lock.json 2>/dev/null \
      && note "put back .devcontainer/devcontainer-lock.json, which the Codespace build rewrote, so the next start updates $d"
    break
  done
fi
run_setup() { # the student's own run (or a Codespace's start-up), so the setup does its whole job
  [ -n "${MS_UPDATE_NO_SETUP:-}" ] && { note "test mode: setup re-run skipped"; return 0; }
  local rc
  if [ "$AUTO" = 1 ]; then MS_UPDATE_BY_HAND=1 bash "$PACK/setup-mac.sh" --yes --from-update >> "$STATE" 2>&1; rc=$?
  else MS_UPDATE_BY_HAND=1 bash "$PACK/setup-mac.sh" --yes --from-update; rc=$?; fi
  note "setup after update finished (exit $rc)"; return "$rc"
}
applied_behind() { # an update an older updater copied in unseen, whose setup did nothing yet (setup-mac.sh)
  local a; a="$(head -1 "$BASE/applied-version.txt" 2>/dev/null | tr -d '\r ')"
  [ -f "$BASE/installed.tsv" ] && { [ -z "$a" ] || vercmp_gt "$CURRENT" "$a"; }
}

if [ "$ROLLBACK" = 1 ]; then
  [ -f "$PREV/VERSION" ] || { echo "No previous version is stored."; exit 1; }
  # A version from before 2026-11-24 adds the daily background update job again (Sol review 2026-11-24): never restored.
  if grep -qF "@('/create', '/tn'" "$PREV/setup-windows.ps1" 2>/dev/null || grep -qF 'launchctl load "$plist"' "$PREV/setup-mac.sh" 2>/dev/null \
     || grep -qF -- '--auto # freeaisetup-update' "$PREV/setup-mac.sh" 2>/dev/null; then
    note "rollback refused: the previous version ($(head -1 "$PREV/VERSION")) would add the daily background update check again"
    echo "The previous version is not restored: it would add the daily background update check again."; exit 1
  fi
  sync_dir "$PREV" "$PACK" || { note "rollback NOT finished: some files could not be written in $PACK"; echo "The previous version could not be put back completely (disk full, or the folder is read-only?)."; exit 1; }
  note "rolled back to $(head -1 "$PACK/VERSION")"; exit 0
fi

CURRENT="$(head -1 "$PACK/VERSION" 2>/dev/null | tr -d '\r ')"; CURRENT="${CURRENT:-0}"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
MANIFEST=""; FILEURL=""
IFS=';' read -r -a SRC <<< "$SOURCES"
asked=0   # two tries per source, then round once more with four (as in install.sh)
for s in "${SRC[@]}" "${SRC[@]}"; do
  asked=$((asked+1)); tries=2; [ "$asked" -gt "${#SRC[@]}" ] && tries=4
  murl="${s%%|*}"; furl="${s#*|}"
  if ! get "$murl" "$WORK/manifest.json" "" "$tries" || ! get "${murl%manifest.json}manifest.sig" "$WORK/manifest.sig" "" "$tries"; then
    note "could not reach ${murl%%/release/*}"; continue
  fi
  openssl base64 -d -A -in "$WORK/manifest.sig" -out "$WORK/sig.bin" 2>/dev/null
  if ! openssl dgst -sha256 -verify "$HERE/pubkey.pem" -signature "$WORK/sig.bin" "$WORK/manifest.json" >/dev/null 2>&1; then
    note "REFUSED: the update from $murl has an invalid signature"; continue
  fi
  MANIFEST="$WORK/manifest.json"; FILEURL="$furl"; break
done
# an update an older updater copied in, whose setup did nothing: finished also when no update source answers now (the
# pack is already here); the setup's own exit code is this run's (d-4de127)
if [ -z "$MANIFEST" ]; then
  if [ "$CHECK_ONLY" = 0 ] && applied_behind; then note "no update source reachable; pack $CURRENT is here but its tools were not brought up to date yet; running the setup now"; run_setup; exit $?; fi
  note "no update source reachable; nothing changed"; exit 0
fi

# the manifest is signed JSON; read it with Python if present, else with a strict line parser
LATEST="$(sed -n 's/^ *"version": *"\([0-9.]*\)".*/\1/p' "$MANIFEST" | head -1)"
NOTES="$(sed -n 's/^ *"notes": *"\(.*\)",$/\1/p' "$MANIFEST" | head -1)"
if ! vercmp_gt "$LATEST" "$CURRENT"; then
  if [ "$CHECK_ONLY" = 0 ] && applied_behind; then note "pack $CURRENT is here but its tools were not brought up to date yet; running the setup now"; run_setup; exit $?; fi
  note "up to date ($CURRENT)"; exit 0
fi
[ "$CHECK_ONLY" = 1 ] && { note "update available: $CURRENT -> $LATEST"; exit 0; }
# MS_START_UPGRADE: start.sh found OpenCode 1.x, which no longer gets the free models, and stopped it for this update
if [ "$AUTO" = 1 ] && [ -z "${MS_START_UPGRADE:-}" ] && pgrep -if "opencode|rstudio" >/dev/null 2>&1; then note "update $LATEST waits: OpenCode or RStudio is open"; exit 0; fi

# files block: lines like   "path": "sha256",
sed -n '/"files": {/,/}/p' "$MANIFEST" | sed -n 's/^ *"\([^"]*\)": *"\([0-9a-f]\{64\}\)",\{0,1\}$/\1 \2/p' > "$WORK/files.txt"
[ -s "$WORK/files.txt" ] || { note "update $LATEST NOT applied: empty file list"; exit 1; }
STAGE="$WORK/stage"; mkdir -p "$STAGE"; (cd "$PACK" && tar -cf - .) | (cd "$STAGE" && tar -xf -)
CHANGED=0
while read -r rel want; do
  case "$rel" in /*|*..*|*:*) note "update $LATEST NOT applied: unsafe path $rel"; exit 1 ;; esac
  dest="$STAGE/$rel"
  if [ -f "$dest" ] && [ "$(sha "$dest")" = "$want" ]; then continue; fi
  url="${FILEURL//\{V\}/$LATEST}"; url="${url//\{P\}/$rel}"
  mkdir -p "$(dirname "$dest")"
  if ! get "$url" "$WORK/dl" "$want"; then note "update $LATEST NOT applied: checksum mismatch or download failed for $rel"; exit 1; fi
  [ -d "$dest" ] && rm -rf "${dest:?}"   # a folder where a file belongs: mv would put the file inside it
  mv -f "$WORK/dl" "$dest" || { note "update $LATEST NOT applied: could not save $rel"; exit 1; }
  CHANGED=$((CHANGED+1))
done < "$WORK/files.txt"
(cd "$STAGE" && find . -type f | sed 's#^\./##') | while IFS= read -r f; do awk -v f="$f" '$1 == f { found = 1 } END { exit !found }' "$WORK/files.txt" || rm -f "$STAGE/$f"; done
chmod +x "$STAGE/setup-mac.sh" "$STAGE/update/update.sh" 2>/dev/null
# The copy for a rollback is made aside and takes the old one's place only when it is complete: a rollback to half a copy
# would delete the files it lacks.
rm -rf "$PREV.tmp" 2>/dev/null
if ! sync_dir "$PACK" "$PREV.tmp" || ! { rm -rf "$PREV"; [ ! -e "$PREV" ]; } || ! mv "$PREV.tmp" "$PREV"; then
  rm -rf "$PREV.tmp" 2>/dev/null
  note "update $LATEST NOT applied: the current version could not be kept for a rollback (disk full?)"; exit 1
fi
if ! sync_dir "$STAGE" "$PACK"; then
  if sync_dir "$PREV" "$PACK"; then back="version $CURRENT was put back"; else back="the pack is incomplete now: paste the install line again"; fi
  note "update $LATEST NOT applied: some files could not be written in $PACK; $back"; exit 1
fi
note "updated $CURRENT -> $LATEST ($CHANGED files)"
[ -n "${MS_UPDATE_NO_SETUP:-}" ] && { note "test mode: setup re-run skipped"; exit 0; }
run_setup; code=$?
mkdir -p "$COURSE_DIR" && echo "$(date '+%Y-%m-%d')  updated the course pack to $LATEST. Notes: $NOTES" >> "$COURSE_DIR/UPDATES.txt"
exit "$code"
