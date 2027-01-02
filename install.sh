#!/bin/bash
# =============================================================================
#  freeAIsetup one-line installer for macOS (and Linux)
#
#  Students paste ONE line into Terminal (Cmd+Space, type "Terminal", Enter):
#
#    curl -fsSL https://raw.githubusercontent.com/giladfeldman/freeAIsetup/main/install.sh | bash
#
#  If GitHub is blocked, the same file comes from jsDelivr (a free public mirror of GitHub):
#
#    curl -fsSL https://cdn.jsdelivr.net/gh/giladfeldman/freeAIsetup@main/install.sh | bash
#
#  Why a pasted line instead of the zip: macOS Gatekeeper blocks scripts a browser downloaded
#  ("cannot be opened because it is from an unidentified developer"). Files curl downloads are not
#  marked that way, and nobody has to find the right file to double-click.
#
#  What it does: downloads the signed list of the current release (manifest), checks its signature
#  against the public key below, downloads every file in that list and checks each file's SHA-256,
#  then starts the normal setup (setup-mac.sh). A file that fails a check stops the install.
#  A stop here (no download, a failed check) offers to send a short report to the teacher's log box, like the
#  setup itself does.
#  If the line was pasted without its ending "| bash", Terminal only shows this file: copy the WHOLE line again.
#  Testing: MS_UPDATE_SOURCES (same format as update/update.sh), MS_SETUP_ARGS, MS_INSTALL_DIR,
#  MS_LOG_URL and MS_LOG_ENV (log box address and "local" marker, as in setup-mac.sh).
# =============================================================================
# Everything is inside main(), called on the last line, so a half-downloaded script runs nothing.
main() {
  set -u
  local PUBKEY='-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEA6GBNEcoCRllHdfOkRQwk
9Z82PoqIo5MyTvsPHBro9g2Mrm/nyCc0mllmRKljYcX/o67z4yYsKpYycQsuZczg
CsIxHDe/ks4CQp1UwXAihkarJfsX3oI77Kj7Cp+R9tBmZw9OTxGrclmtMVTGVeGL
MPRU69NthpxlIznQoYPRu1DikktWAr+kmhbQMlV4zY4OMRjzj4suuODZTkdrETky
j2MTH3y/Xi0VRtu2JJ3O6nPfNg8VU3IUJPXh3102ZR7F77hcUxMyhR1meVb7XRew
iZ3TxHJ2G++qnS4rdZohxs4BSYrh5Q5c6geNzNZh0FNWEoeOdVqg5qInGgBIIjC6
vvO4oM3wDl33lsD59GKvP2VZvv2hWTx6uvbmBoRzIR6D1ynvk4J4FQW8Cl3769Kb
CV0KHKp94sa+RS3R8jjDk7QL9Wseo0CQOXsiK7IYitawCcpffLtzdeo5fvHiGZHl
fYLUKs+KlwabPzetzAsEq4vOZazV0eyeYWRWuNSATmUNAgMBAAE=
-----END PUBLIC KEY-----'
  local DEFAULT='https://raw.githubusercontent.com/giladfeldman/freeAIsetup/main/release/manifest.json|https://raw.githubusercontent.com/giladfeldman/freeAIsetup/v{V}/{P};https://cdn.jsdelivr.net/gh/giladfeldman/freeAIsetup@main/release/manifest.json|https://cdn.jsdelivr.net/gh/giladfeldman/freeAIsetup@v{V}/{P}'
  local SOURCES="${MS_UPDATE_SOURCES:-$DEFAULT}"
  local WORK; WORK="$(mktemp -d)"
  # get <address> <file> [<sha256>] [<tries>]: up to 5 tries, waiting a little longer each time. curl's own --retry leaves out a
  # connection cut part-way (curl error 56), which stopped the whole setup (d-74631c); a file that arrives damaged is
  # fetched again too. What went wrong is kept for the report.
  get() { local u n=1 why most="${4:-5}"
    while :; do
      u="$1"; case "$u" in http*) case "$u" in *\?*) u="$u&t=$(date +%s)" ;; *) u="$u?t=$(date +%s)" ;; esac ;; esac
      if why="$(curl -fsSL --connect-timeout 20 -m 120 -y 30 -Y 1 -A "freeAIsetup-installer" -o "$2" "$u" 2>&1)"; then
        if [ -z "${3:-}" ] || [ "$(sha "$2")" = "$3" ]; then return 0; fi
        why="the file does not match its checksum"
      fi
      echo "try $n of $most, $1: $why" >> "$NOTES"
      [ "$n" -ge "$most" ] && return 1
      echo "  A download did not finish; trying again ($n of $((most-1)))..."; sleep "$n"; n=$((n+1))
    done; }
  sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
  printf '%s\n' "$PUBKEY" > "$WORK/pub.pem"
  # Everything the installer saw, for the report a student may send when it stops (a stop here used to reach nobody).
  local NOTES="$WORK/notes.txt" VER="installer"; : > "$NOTES"
  stop_report() { # $1 = step, $2 = why. Asks on the keyboard (this script itself arrives through a pipe).
    local a="" plat body id box="${MS_LOG_URL:-https://freeaisetup-logs.giladfel.workers.dev}" w
    # names out (the same rules as setup-mac.sh scrub): home folder, then the user and computer name - 4+ letters, or
    # 2+ when a letter is outside English (a short Chinese name; production 2026-11-30) - as plain text, any letters
    names_out() { local t="$1" w tl='~'; t="${t//"$HOME"/$tl}"
      for w in "$(id -un)" "$(hostname -s 2>/dev/null)"; do
        { [ "${#w}" -ge 4 ] || { [ "${#w}" -ge 2 ] && [ -n "$(printf '%s' "$w" | LC_ALL=C tr -d ' -~')" ]; }; } && t="${t//"$w"/<name>}"
      done; printf '%s' "$t"; }
    # then logins, e-mail addresses and other accounts' folders, byte by byte (LC_ALL=C); if sed still stops part-way
    # (macOS sed on bytes that are not valid text; d-27d232), again with such bytes shown as '?': never sent cut short
    scrub_i() { local t="$1" o
      o="$(printf '%s' "$t" | LC_ALL=C sed -E -e 's#://[^/[:space:]:@]+(:[^/[:space:]@]*)?@#://<login>@#g' -e 's#[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}#<e-mail>#g' -e 's#/accounts/[0-9a-fA-F]{32}#/accounts/<account>#g' -e 's#/(Users|home)/[^/[:space:]"'"'"'<>:]+( [^/[:space:]"'"'"'<>:]+){0,3}/#/\1/<name>/#g' -e 's#/(Users|home)/[^/[:space:]"'"'"']+#/\1/<name>#g')" \
        || o="$(printf '%s' "$t" | LC_ALL=C tr -c '\11\12\15\40-\176' '?' | LC_ALL=C sed -E -e 's#://[^/[:space:]:@]+(:[^/[:space:]@]*)?@#://<login>@#g' -e 's#[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}#<e-mail>#g' -e 's#/accounts/[0-9a-fA-F]{32}#/accounts/<account>#g' -e 's#/(Users|home)/[^/[:space:]"'"'"'<>:]+( [^/[:space:]"'"'"'<>:]+){0,3}/#/\1/<name>/#g' -e 's#/(Users|home)/[^/[:space:]"'"'"']+#/\1/<name>#g')"
      printf '%s' "$o"; }
    box="${box%/}"; plat=mac; [ "$(uname -s)" = Darwin ] || plat=linux; [ -n "${CODESPACES:-}" ] && plat=codespace
    # the anonymous result message of the setup (setup-mac.sh send_result) for a stop here: no name, no log, no ID;
    # MS_NO_COUNT=1 switches it off. Sent whatever the answer below.
    if [ -z "${MS_NO_COUNT:-}" ]; then
      # names removed like the setup's scrub (setup-mac.sh): home folder, user and computer name, a login inside an
      # address, e-mail addresses, other accounts' folders (Sol review 2026-11-24)
      local js os r u h; u="$(id -un)"; h="$(hostname -s 2>/dev/null)"
      js() { scrub_i "$(names_out "$1")" | LC_ALL=C sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | LC_ALL=C tr -d '\000-\037'; }
      os="$(uname -s) $(sw_vers -productVersion 2>/dev/null || uname -r)"
      r="{\"v\":1,\"platform\":\"$plat\",\"version\":\"$VER\",\"os\":\"$(js "$os")\",\"arch\":\"$(uname -m)\",\"outcome\":\"failed\",\"stage\":\"installer\",\"mode\":\"installer\",\"parts\":\"\",\"minutes\":0,\"issues\":[[\"FAIL\",\"$(js "$1")\",\"$(js "$2")\",\"installer\"]]}"
      if [ -n "${MS_LOG_ENV:-}" ]; then printf '%s' "$r" | curl -fsS --max-time 20 -X POST -H 'x-freeaisetup: 1' -H "x-freeaisetup-env: $MS_LOG_ENV" --data-binary @- "$box/result" >/dev/null 2>&1
      else printf '%s' "$r" | curl -fsS --max-time 20 -X POST -H 'x-freeaisetup: 1' --data-binary @- "$box/result" >/dev/null 2>&1; fi
    fi
    if (exec < /dev/tty) 2>/dev/null; then
      printf '  Send a short report to your teacher, so they can see what went wrong?\n  It holds what the installer saw; your user name and logins inside addresses are removed.\n  Enter = yes, anything else = no. [Y/n] '
      read -r a < /dev/tty || a="n"
    else return 0   # no terminal to ask on: send nothing (a report goes only with the student's yes)
    fi
    case "$a" in ""|[yY]|[yY][eE][sS]) ;; *) return 0 ;; esac   # only Enter or a typed yes sends; anything else (No, nope, a slip) does not
    body="$(printf '== installer (install.sh) ==\nFAIL  %s  %s\n\n%s %s %s, bash %s\n\n' "$1" "$2" "$(uname -s)" "$(sw_vers -productVersion 2>/dev/null || uname -r)" "$(uname -m)" "$BASH_VERSION"; cat "$NOTES")"
    body="$(scrub_i "$(names_out "$body")")"
    if [ -n "${MS_LOG_ENV:-}" ]; then
      id="$(printf '%s' "$body" | curl -fsS --max-time 60 -X POST -H 'x-freeaisetup: 1' -H "x-freeaisetup-env: $MS_LOG_ENV" --data-binary @- "$box/upload?platform=$plat&version=$VER&result=failed" 2>/dev/null | tr -d '\r\n ')"
    else
      id="$(printf '%s' "$body" | curl -fsS --max-time 60 -X POST -H 'x-freeaisetup: 1' --data-binary @- "$box/upload?platform=$plat&version=$VER&result=failed" 2>/dev/null | tr -d '\r\n ')"
    fi
    if [ -n "$id" ]; then echo "  Sent. Your code is $id. Tell your teacher this code."
    else echo "  Could not send it (no internet, or the class log box is full for today). Take a photo of this window for your teacher instead."; fi
  }

  echo ""
  echo "  MetaScience course setup: downloading the setup files..."
  local MANIFEST="" FILEURL="" s murl furl
  local IFS_OLD="$IFS"; IFS=';'; local SRC; read -r -a SRC <<< "$SOURCES"; IFS="$IFS_OLD"
  # two tries per source, then round once more with four: where GitHub is blocked, the second source must come soon
  local asked=0 tries
  for s in "${SRC[@]}" "${SRC[@]}"; do
    asked=$((asked+1)); tries=2; [ "$asked" -gt "${#SRC[@]}" ] && tries=4
    murl="${s%%|*}"; furl="${s#*|}"
    if ! get "$murl" "$WORK/manifest.json" "" "$tries" || ! get "${murl%manifest.json}manifest.sig" "$WORK/manifest.sig" "" "$tries"; then
      echo "could not read $murl" >> "$NOTES"; echo "  Could not reach ${murl%%/release/*} ; trying another source."; continue
    fi
    openssl base64 -d -A -in "$WORK/manifest.sig" -out "$WORK/sig.bin" 2>/dev/null
    if ! openssl dgst -sha256 -verify "$WORK/pub.pem" -signature "$WORK/sig.bin" "$WORK/manifest.json" >/dev/null 2>&1; then
      echo "signature check failed: $murl (openssl: $(command -v openssl || echo missing))" >> "$NOTES"
      echo "  The files at $murl failed the signature check; trying another source."; continue
    fi
    MANIFEST="$WORK/manifest.json"; FILEURL="$furl"; break
  done
  if [ -z "$MANIFEST" ]; then
    echo ""
    echo "  The setup files could not be downloaded. Check the internet connection and paste the line again."
    echo "  If it still fails, show this window to the teacher."
    stop_report "Installer download" "no source gave a signed file list"
    return 1
  fi

  VER="$(sed -n 's/^ *"version": *"\([0-9.]*\)".*/\1/p' "$MANIFEST" | head -1)"
  sed -n '/"files": {/,/}/p' "$MANIFEST" | sed -n 's/^ *"\([^"]*\)": *"\([0-9a-f]\{64\}\)",\{0,1\}$/\1 \2/p' > "$WORK/files.txt"
  [ -s "$WORK/files.txt" ] || { echo "  The file list is empty; show this window to the teacher."; stop_report "Installer files" "the file list is empty"; return 1; }
  local DIR="${MS_INSTALL_DIR:-$HOME/.metascience-installer}/$VER"
  # Files that an earlier, interrupted try already downloaded are kept when they pass their check; anything in the folder
  # that is not in the signed list is removed.
  mkdir -p "$DIR"
  (cd "$DIR" && find . ! -type d | sed 's#^\./##') | while IFS= read -r f; do
    awk -v f="$f" '$1 == f { found = 1 } END { exit !found }' "$WORK/files.txt" || rm -f "$DIR/$f"; done
  local rel want url
  while read -r rel want; do
    case "$rel" in /*|*..*|*:*) echo "  Unsafe path in the file list: $rel. Show this window to the teacher."; stop_report "Installer files" "unsafe path in the file list: $rel"; return 1 ;; esac
    url="${FILEURL//\{V\}/$VER}"; url="${url//\{P\}/$rel}"
    mkdir -p "$(dirname "$DIR/$rel")"
    if [ -f "$DIR/$rel" ] && [ ! -L "$DIR/$rel" ] && [ "$(sha "$DIR/$rel")" = "$want" ]; then continue; fi
    if ! get "$url" "$WORK/dl" "$want"; then
      echo "  Download stopped at $rel. Paste the line again; if it fails twice, show this window to the teacher."
      stop_report "Installer files" "download or checksum failed at $rel"; return 1
    fi
    [ -d "$DIR/$rel" ] && rm -rf "${DIR:?}/$rel"   # a folder where a file belongs: mv would put the file inside it
    if ! mv -f "$WORK/dl" "$DIR/$rel" 2>> "$NOTES"; then
      echo "  Could not save $rel in $DIR (is the disk full?). Show this window to the teacher."
      stop_report "Installer files" "could not save $rel"; return 1
    fi
  done < "$WORK/files.txt"
  rm -rf "$WORK"
  chmod +x "$DIR/setup-mac.sh" "$DIR/update/update.sh" 2>/dev/null
  echo "  Version $VER downloaded and checked. Starting the setup..."
  echo ""
  # The setup asks questions (and the Mac password): read them from the keyboard, not from this pipe.
  # shellcheck disable=SC2086
  if (exec < /dev/tty) 2>/dev/null; then bash "$DIR/setup-mac.sh" ${MS_SETUP_ARGS:-} < /dev/tty
  else bash "$DIR/setup-mac.sh" ${MS_SETUP_ARGS:-}; fi
}
main "$@"
# SEEING THIS TEXT IN YOUR TERMINAL? Then the line was pasted without its ending  | bash
# Nothing was installed. Copy the WHOLE line from the guide again, including  | bash  at the end, and press Enter.
