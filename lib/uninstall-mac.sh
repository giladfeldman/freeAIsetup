#!/bin/bash
# =============================================================================
#  Meta-science course: remove some or all of what the setup installed (macOS, and Linux used for testing)
#  Removes ONLY what the setup itself recorded installing (installed.tsv, written by setup-mac.sh since 2026-11-12).
#  Software that was on this computer before the setup is not in that record and is never touched.
#  Your course folder is kept unless you type DELETE when asked (or pass --remove-course together with --yes).
#
#  Start it with:  bash setup-mac.sh --uninstall     (from the pack folder ~/Library/Application Support/MetaScience/pack)
#  or:             bash lib/uninstall-mac.sh [--components=rstudio,quarto|all] [--yes [--remove-course]] [--dry-run]   (--parts= is the same)
#  Parts: rstudio, r, quarto, node, vscode, web, codex, claude, articles, vibe, consult, ai (the AI assistant, Git, uv, this pack and the daily update check of older setups), all.
#  Written for bash 3.2 (the macOS default).
# =============================================================================
set -u
PARTS_ARG=""; YES=0; DRY_RUN=0; REMOVE_COURSE=0
for arg in "$@"; do
  case "$arg" in
    --parts=*|--components=*) PARTS_ARG="${arg#*=}" ;;
    --yes|-y) YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --remove-course) REMOVE_COURSE=1 ;;
    --help|-h) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg (try --help)"; exit 2 ;;
  esac
done
if [ "$(uname -s)" = Darwin ]; then PLATFORM=mac; PACK_DIR="$HOME/Library/Application Support/MetaScience/pack"
else PLATFORM=linux; PACK_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/metascience/pack"; fi
STATE_DIR="${MS_STATE_DIR:-$(dirname "$PACK_DIR")}"
PACK_DIR="$STATE_DIR/pack"            # setup-mac.sh keeps the pack inside the state folder
RECORD="$STATE_DIR/installed.tsv"
LOG_FILE="${TMPDIR:-/tmp}/metascience-uninstall-$(date +%Y%m%d-%H%M%S).log"
FAKE="${MS_TEST_FAKE_UNINSTALL:-}"     # tests: other programs' uninstallers are only named, never run
SUDO=""; [ "$(id -u)" != 0 ] && SUDO="sudo"
TAB="$(printf '\t')"
GROUPS_ORDER="rstudio r quarto node vscode web codex claude articles vibe consult core"
group_name() {
  case "$1" in rstudio) echo "RStudio" ;; r) echo "R and the course R packages" ;; quarto) echo "Quarto" ;; node) echo "Node.js" ;;
    vscode) echo "VS Code and the add-ons the setup added to it (OpenCode, Python)" ;;
    web) echo "Website tools (GitHub CLI, Vercel, Neon, Railway) and their sign-ins" ;; codex) echo "Codex and its sign-in" ;;
    claude) echo "Claude Code and its sign-in" ;;
    articles) echo "article-finder (the AI skill) and its settings (your ArticleLibrary folder of articles is kept)" ;;
    vibe) echo "Mistral Vibe and its settings" ;;
    consult) echo "consult (the AI skill) and its settings and consent records" ;;
    core) echo "The AI assistant and the setup's own tools (OpenCode, Git, uv, this course pack, and the daily update check of older setups)" ;; esac
}
FAILED=0
say()  { printf '%s\n' "$*" | tee -a "$LOG_FILE"; }
ok()   { say "  OK    $1${2:+  ($2)}"; }
fail() { say "  FAIL  $1${2:+  ($2)}"; FAILED=$((FAILED+1)); }
run()  { # another program's own remover: logged; in a test only named
  echo "\$ $*" >> "$LOG_FILE"
  if [ -n "$FAKE" ]; then echo "would run: $*" >> "$LOG_FILE"; return 0; fi
  "$@" >> "$LOG_FILE" 2>&1
}
have() { command -v "$1" >/dev/null 2>&1; }

# ---- what the setup installed -------------------------------------------------------------------------------
ITEMS=""   # lines: part TAB kind TAB target (the record, plus the pack and its update check, which only the setup makes)
[ -f "$RECORD" ] && ITEMS="$(grep -v '^[[:space:]]*$' "$RECORD")"
add_item() { case "$ITEMS" in *"$TAB$1$TAB"*) ;; *) ITEMS="${ITEMS:+$ITEMS
}core$TAB$1$TAB$2" ;; esac; }
add_item pack "$PACK_DIR"
if [ "$PLATFORM" = mac ]; then add_item launchd "$HOME/Library/LaunchAgents/org.freeaisetup.update.plist"; else add_item cron freeaisetup-update; fi
items_of() { printf '%s\n' "$ITEMS" | awk -F'\t' -v p="$1" '$1 == p'; }
PRESENT=""; for g in $GROUPS_ORDER; do [ -n "$(items_of "$g")" ] && PRESENT="$PRESENT $g"; done; PRESENT="${PRESENT# }"
COURSE="$(items_of course | head -1 | cut -f3)"

say "MetaScience course setup: remove what the setup installed   (log: $LOG_FILE)"
[ "$DRY_RUN" = 1 ] && say "DRY RUN: nothing will be changed."
if [ ! -f "$RECORD" ]; then
  say "This computer has no record of the programs the setup installed (setups before November 2026 kept none)."
  say "So only the course pack and the daily update check of older setups can be removed here. Other programs: drag them from"
  say "Applications to the Bin, or ask the teacher."
fi

# ---- choose -------------------------------------------------------------------------------------------------
CHOSEN=""
if [ -n "$PARTS_ARG" ]; then
  for w in $(printf '%s' "$PARTS_ARG" | tr ',;' '  ' | tr 'A-Z' 'a-z'); do
    case "$w" in all) CHOSEN="$CHOSEN $PRESENT" ;; ai|core) CHOSEN="$CHOSEN core" ;; rstudio|r|quarto|node|vscode|web|codex|claude|articles|vibe|consult) CHOSEN="$CHOSEN $w" ;; python) ;;
      *) say "Unknown part: $w. Use any of: rstudio, r, quarto, node, vscode, web, codex, claude, articles, vibe, consult, ai, all."; exit 2 ;; esac
  done
elif [ "$YES" = 1 ]; then say "Say what to remove with --components (for example --components=rstudio,quarto, or --components=all)."; exit 2
else
  say ""; say "The setup installed these on this computer. Things that were here before the setup are not listed and are never touched."
  i=0; for g in $PRESENT; do i=$((i+1)); extra=""
    [ "$g" = r ] && { n="$(printf '%s\n' "$ITEMS" | awk -F'\t' '$2 == "rpkg"' | wc -l | tr -d ' ')"; [ "$n" != 0 ] && extra=" ($n R packages)"; }
    say "  $i. $(group_name "$g")$extra"; done
  printf 'Type the numbers to remove (for example 1 3), A for all of them, or press Enter to cancel: '; read -r a || a=""
  case "$a" in a|A|all|ALL) CHOSEN="$PRESENT" ;; *)
    for n in $(printf '%s' "$a" | tr ',;' '  '); do
      case "$n" in *[!0-9]*) say "  '$n' is not a number from the list; nothing was removed."; exit 2 ;; esac
      g="$(printf '%s' "$PRESENT" | cut -d' ' -f"$n" 2>/dev/null)"
      if [ "$n" -lt 1 ] || [ -z "$g" ] || [ "$n" -gt "$(echo $PRESENT | wc -w)" ]; then say "  '$n' is not a number from the list; nothing was removed."; exit 2; fi
      CHOSEN="$CHOSEN $g"
    done ;;
  esac
fi
c=""; for g in $PRESENT; do case " $CHOSEN " in *" $g "*) c="$c $g" ;; esac; done; CHOSEN="${c# }"
REMOVE_COURSE_NOW=0
if [ -n "$COURSE" ] && [ -d "$COURSE" ]; then
  if [ "$YES" = 1 ]; then REMOVE_COURSE_NOW="$REMOVE_COURSE"
  elif [ "$DRY_RUN" = 0 ]; then
    say ""; say "Your course folder $COURSE holds your course work, notes and the Python course packages."
    printf 'To delete it too, type DELETE (this cannot be undone). Press Enter to keep it: '; read -r a || a=""
    [ "$a" = DELETE ] && REMOVE_COURSE_NOW=1
  fi
fi
if [ -z "$CHOSEN" ] && [ "$REMOVE_COURSE_NOW" = 0 ]; then say "Nothing was removed."; exit 0; fi
# Mistral Vibe runs on the Python that uv keeps, which goes with the AI part (uvdata): left behind it would not start
case " $CHOSEN " in *" core "*) case " $PRESENT " in *" vibe "*) case " $CHOSEN " in *" vibe "*) ;; *)
  CHOSEN="$CHOSEN vibe"; say ""; say "Mistral Vibe is removed too: it runs on the Python that goes with the AI assistant." ;; esac ;; esac ;; esac
# The course pack holds this uninstall. If other parts the setup installed stay on this computer, the pack stays
# too, so the student can come back and remove those parts later.
KEEP_PACK=0
case " $CHOSEN " in *" core "*)
  for g in $PRESENT; do [ "$g" = core ] && continue; case " $CHOSEN " in *" $g "*) ;; *) KEEP_PACK=1 ;; esac; done ;; esac
[ "$KEEP_PACK" = 1 ] && { say ""; say "The course pack stays until the other parts are removed, so you can run the uninstall again."; }
if [ "$YES" = 0 ] && [ "$DRY_RUN" = 0 ]; then
  what=""; for g in $CHOSEN; do what="$what; $(group_name "$g")"; done; [ "$REMOVE_COURSE_NOW" = 1 ] && what="$what; your course folder"
  say ""; printf 'Remove: %s? Your Mac password may be needed for some programs. [y/N] ' "${what#; }"; read -r a || a=""
  case "$a" in y|Y|yes|YES) ;; *) say "Nothing was removed."; exit 0 ;; esac
fi

# ---- remove ---------------------------------------------------------------------------------------------------
# order: R packages before R, uv's data before uv, VS Code's add-ons before VS Code, the update check, programs,
# folders, the pack, then PATH lines
prio() { case "$1" in rpkg) echo 0 ;; uvdata) echo 1 ;; vsext|launchd|cron) echo 2 ;; brew|cask|apt) echo 3 ;; homebrew) echo 4 ;;
  dir|file|pkgdir|clt) echo 5 ;; pack) echo 6 ;; path) echo 7 ;; *) echo 8 ;; esac; }
# Inside $( ) every case pattern starts with '(': macOS's own bash 3.2 otherwise reads the pattern's ')' as the end of
# the $( ) and the uninstall stopped at once ("part: unbound variable"; real Mac, 2026-12-04). tests/bash32_case.py
TODO="$(printf '%s\n' "$ITEMS" | while IFS="$TAB" read -r part kind target; do
  [ "$KEEP_PACK" = 1 ] && [ "$kind" = pack ] && continue
  # the daily update check of setups before 2026-11-24 goes in every uninstall, even one of a single part (owner
  # directive 2026-11-24: nothing of the setup runs on its own)
  case "$kind" in (launchd|cron) printf '%s\t%s\t%s\t%s\n' "$(prio "$kind")" "$part" "$kind" "$target"; continue ;; esac
  case " $CHOSEN " in (*" $part "*) printf '%s\t%s\t%s\t%s\n' "$(prio "$kind")" "$part" "$kind" "$target" ;; esac; done | sort -s -n -k1,1 | cut -f2-)"
[ "$REMOVE_COURSE_NOW" = 1 ] && TODO="${TODO:+$TODO
}course${TAB}dir$TAB$COURSE"
# the pack's OpenCode add-on in the course folder, compared now with the pack's own copy (the pack may go below; d-eaab8c)
ADDON_DIR="${COURSE:-${METASCIENCE_DIR:-$HOME/MetaScience}}"; ADDON="$ADDON_DIR/.opencode/plugins/free-ai-switch.js"; ADDON_SAME=0
[ -f "$ADDON" ] && cmp -s "$ADDON" "$PACK_DIR/course-kit/.opencode/plugins/free-ai-switch.js" && ADDON_SAME=1
# A record line is trusted only when it can be one of the setup's own: the file can be damaged or changed, and what it
# names is deleted, for some kinds with the Mac password. refusal prints why a line is not used, nothing when it is fine.
refusal() { # $1 = kind, $2 = target
  local t="$2" p
  case "$1" in
    rpkg) case "$t" in [A-Za-z]*) ;; *) echo "not an R package name"; return ;; esac; case "$t" in *[!A-Za-z0-9.]*) echo "not an R package name" ;; esac; return ;;
    vsext) case "$t" in *[!A-Za-z0-9._-]*|.*|-*|*.) echo "not an add-on name" ;; *?.?*) ;; *) echo "not an add-on name" ;; esac; return ;;
    brew|cask|apt) case "$t" in [A-Za-z0-9]*) ;; *) echo "not a program name"; return ;; esac; case "$t" in *[!A-Za-z0-9@+._:/-]*) echo "not a program name" ;; esac; return ;;
    uvdata|homebrew|cron) return ;;
    dir|file|pack|pkgdir|clt|launchd|path|pathdir|rcfile) ;;
    *) echo "this uninstaller does not know this kind of entry"; return ;;
  esac
  case "$t" in /*) ;; *) echo "not a full path"; return ;; esac
  case "$t/" in */../*|*/./*) echo "not a plain path"; return ;; esac
  while [ "$t" != "${t%/}" ]; do t="${t%/}"; done
  case "$1" in path|pathdir) return ;; esac   # a line of a start-up file, or a folder removed only when it is empty
  case "$t" in ""|/*/*) ;; *) echo "a folder of the whole computer"; return ;; esac
  [ -n "$t" ] || { echo "the whole disk"; return; }
  case "${HOME%/}/" in "$t"/*) echo "it holds your home folder"; return ;; esac
  for p in Documents Desktop Downloads Pictures Movies Music Public Library "Library/Application Support" Library/LaunchAgents Applications \
           .config .local .local/bin .local/share .local/state .cache .ssh; do
    [ "$t" = "${HOME%/}/$p" ] && { echo "your own $p folder"; return; }; done
  case "$1" in pkgdir|clt) # removed with the Mac password: only what the setup itself installs for the whole Mac
    [ -n "$FAKE" ] && case "$t" in "${HOME%/}"/*) ;; *) return ;; esac   # tests use scratch folders and never the password
    case "$t" in /Applications/*/*) echo "not a program the setup installs for the whole Mac" ;; /Applications/*.app|/Applications/quarto) ;;
      /Library/Frameworks/R.framework|/Library/Developer/CommandLineTools) ;; *) echo "not a program the setup installs for the whole Mac" ;; esac ;;
  esac
}
checked=""; while IFS="$TAB" read -r part kind target; do
  [ -n "$kind" ] || continue
  why="$(refusal "$kind" "$target")"
  if [ -n "$why" ]; then fail "$kind $target" "not removed, $why; the setup's record of what it installed may be damaged. Show this to the teacher"
  else checked="${checked:+$checked
}$part$TAB$kind$TAB$target"; fi
done <<EOF
$TODO
EOF
TODO="$checked"
DONE=""   # lines of the record that are gone now
done_item() { DONE="$DONE
$1$TAB$2$TAB$3"; }
say ""
# Mistral Vibe can keep its sign-in in the computer's own password store, outside its folders: its own command signs
# out, first (it needs its Python). Only when the setup found no sign-in folder before it: otherwise the sign-in is the
# student's own. macOS has no "timeout" command, so a sign-out that does not answer is stopped here after 2 minutes.
vb="$(printf '%s\n' "$TODO" | awk -F'\t' '$1 == "vibe" && $2 == "file" && $3 ~ /\/vibe$/ {print $3; exit}')"
vbhome="$(printf '%s\n' "$TODO" | awk -F'\t' '$1 == "vibe" && $2 == "dir" && $3 ~ /\/[.]vibe$/ {print $3; exit}')"
if [ -n "$vb" ] && [ -x "$vb" ] && [ -n "$vbhome" ] && [ -d "$vbhome" ]; then
  if [ "$DRY_RUN" = 1 ]; then say "  [dry-run] sign out of Mistral Vibe"
  else
    vbok=0; for try in 1 2; do   # twice: a slow laptop can pass Vibe's own 30-second limit
      echo "\$ $vb logout" >> "$LOG_FILE"; n=0
      if [ -n "$FAKE" ]; then echo "would run: $vb logout" >> "$LOG_FILE"; true & vbpid=$!
      else "$vb" logout < /dev/null >> "$LOG_FILE" 2>&1 & vbpid=$!; fi
      while kill -0 "$vbpid" 2>/dev/null && [ "$n" -lt 120 ]; do sleep 1; n=$((n+1)); done
      kill "$vbpid" 2>/dev/null
      wait "$vbpid" 2>/dev/null && { vbok=1; break; }
    done
    if [ "$vbok" = 1 ]; then ok "Mistral Vibe" "signed out"
    else say "  Mistral Vibe could not sign out by itself. Its sign-in may stay in your computer's password store (on a Mac: Keychain Access, entries named ai.mistral.vibe); you can delete them there."; fi
  fi
fi
rp="$(printf '%s\n' "$TODO" | awk -F'\t' '$2 == "rpkg" {printf "%s'\''%s'\''", (n++ ? "," : ""), $3}')"
if [ -n "$rp" ]; then
  np="$(printf '%s\n' "$TODO" | awk -F'\t' '$2 == "rpkg"' | wc -l | tr -d ' ')"
  if [ "$DRY_RUN" = 1 ]; then say "  [dry-run] remove $np R packages"
  elif ! have Rscript && [ -z "$FAKE" ]; then fail "R packages" "R is not found, so its packages cannot be removed this way"
  elif run Rscript -e "suppressWarnings(remove.packages(c($rp), lib=strsplit(Sys.getenv('R_LIBS_USER'), ':', fixed=TRUE)[[1]][1]))"; then ok "R packages" "$np removed"
    while IFS="$TAB" read -r part kind target; do [ "$kind" = rpkg ] && done_item "$part" "$kind" "$target"; done <<EOF
$TODO
EOF
  else fail "R packages" "R could not remove them; see $LOG_FILE"; fi
fi
# VS Code add-ons the setup added: removed with VS Code's own command (an add-on the student had before is not in the
# record). Removing the Python add-on also removes the ones it brought, so whether each is gone is read from VS Code's
# own list afterwards. With VS Code already gone, its add-on folders (named <id>-<version>) are deleted directly.
ext="$(printf '%s\n' "$TODO" | awk -F'\t' '$2 == "vsext" {print $3}')"
if [ -n "$ext" ]; then
  # tests: MS_TEST_CODE_DIR = a scratch add-on and settings folder, so the real VS Code command runs without touching a
  # real VS Code; with only MS_TEST_FAKE_UNINSTALL the command is just named in the log
  iso=(); [ -n "${MS_TEST_CODE_DIR:-}" ] && iso=(--extensions-dir "$MS_TEST_CODE_DIR/ext" --user-data-dir "$MS_TEST_CODE_DIR/data")
  extdir="$HOME/.vscode/extensions"; [ -n "${MS_TEST_CODE_DIR:-}" ] && extdir="$MS_TEST_CODE_DIR/ext"
  name_only=0; [ -n "$FAKE" ] && [ -z "${MS_TEST_CODE_DIR:-}" ] && name_only=1
  # VS Code's own code command only: a "code" on PATH can be another editor built from VS Code (Cursor and others), and
  # running that one would remove the add-ons of the same name from that editor
  codecli=""
  for c in "$(command -v code 2>/dev/null)" "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"            "$HOME/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"; do
    [ -n "$c" ] && [ -x "$c" ] || continue
    case "$("$c" --help 2>/dev/null | head -1)" in "Visual Studio Code "[0-9]*.[0-9]*|"Visual Studio Code - Insiders "[0-9]*.[0-9]*) codecli="$c"; break ;; esac
    echo "not VS Code's code command, not used: $c" >> "$LOG_FILE"
  done
  [ "$name_only" = 1 ] && codecli=code
  [ -n "${MS_TEST_NO_CODE:-}" ] && codecli=""   # tests: VS Code already gone
  if [ "$DRY_RUN" = 1 ]; then say "  [dry-run] remove the VS Code add-ons $(echo $ext)"
  elif [ -n "$codecli" ]; then
    for e in $ext; do
      if [ "$name_only" = 1 ]; then run code --uninstall-extension "$e"
      else echo "\$ $codecli --uninstall-extension $e" >> "$LOG_FILE"; "$codecli" ${iso[@]+"${iso[@]}"} --uninstall-extension "$e" >> "$LOG_FILE" 2>&1; fi
    done   # "not installed" when the Python add-on took it along
    left=" "; [ "$name_only" = 1 ] || left=" $("$codecli" ${iso[@]+"${iso[@]}"} --list-extensions 2>/dev/null | tr 'A-Z' 'a-z' | tr -d '\r' | tr '\n' ' ') "
    gone=""; for e in $ext; do
      case "$left" in *" $(printf '%s' "$e" | tr 'A-Z' 'a-z') "*) fail "VS Code add-on $e" "VS Code could not remove it; remove it in VS Code (Extensions view)" ;;
        *) gone="$gone $e"; done_item vscode vsext "$e" ;; esac; done
    [ -n "$gone" ] && ok "VS Code add-ons" "removed:$gone"
  else
    okall=1; for e in $ext; do for d in "$extdir/$e"-*; do [ -d "$d" ] || continue; rm -rf "$d" 2>>"$LOG_FILE" || okall=0; done; done
    if [ "$okall" = 1 ]; then for e in $ext; do done_item vscode vsext "$e"; done; ok "VS Code add-ons" "VS Code is gone; its add-on folders were removed"
    else fail "VS Code add-ons" "could not delete some add-on folders in $extdir"; fi
  fi
fi
HOMEBREW_NOTE=""
while IFS="$TAB" read -r part kind target; do
  [ -n "$kind" ] || continue
  case "$kind" in rpkg|path|pathdir|vsext|rcfile) continue ;; esac
  if [ "$DRY_RUN" = 1 ]; then say "  [dry-run] remove $kind $target"; continue; fi
  case "$kind" in
    # uv's own clean-up makes its data folder when there was none (real Apple-chip Mac, 2026-12-04: ~/.local/share/uv
    # appeared only after the uninstall): a uv folder missing before these commands goes again, one already there stays
    uvdata) uvnew=""; for d in "${XDG_DATA_HOME:-$HOME/.local/share}/uv" "${UV_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/uv}"; do
              [ -e "$d" ] || uvnew="$uvnew$d$TAB"; done
            if have uv || [ -n "$FAKE" ]; then run uv cache clean; run uv python uninstall --all; fi
            [ -n "$FAKE" ] && [ -n "${MS_TEST_UV_MAKES_DIRS:-}" ] && mkdir -p "${XDG_DATA_HOME:-$HOME/.local/share}/uv/python"  # tests: what real uv does
            printf '%s' "$uvnew" | tr "$TAB" '\n' | while IFS= read -r d; do
              [ -n "$d" ] && [ -e "$d" ] && rm -rf "$d" && echo "removed $d (uv made it during the uninstall)" >> "$LOG_FILE"; done
            ok "Python and downloads kept by uv" "removed"; done_item "$part" "$kind" "$target" ;;
    launchd) if [ -f "$target" ] || [ -n "$FAKE" ]; then run launchctl unload "$target"; [ -n "$FAKE" ] || rm -f "$target"; fi
             # still loaded without its file (a newer setup removed the file while the job ran): unload it by name
             if [ -n "$FAKE" ]; then echo "would run: launchctl remove org.freeaisetup.update" >> "$LOG_FILE"
             else launchctl remove org.freeaisetup.update >/dev/null 2>&1; fi
             ok "Daily update check" "removed"; done_item "$part" "$kind" "$target" ;;
    cron) if [ -n "$FAKE" ] || crontab -l 2>/dev/null | grep -q "$target"; then
            if [ -n "$FAKE" ]; then echo "would run: crontab without $target" >> "$LOG_FILE"
            else crontab -l 2>/dev/null | grep -v "$target" | crontab -; fi
          fi; ok "Daily update check" "removed"; done_item "$part" "$kind" "$target" ;;
    brew|cask)
      if ! have brew && [ -z "$FAKE" ]; then fail "$target" "Homebrew is not found; remove it by hand"; continue; fi
      if [ "$kind" = cask ]; then run brew uninstall --cask "$target"; else run brew uninstall "$target"; fi \
        && { ok "$target" "removed"; done_item "$part" "$kind" "$target"; } || fail "$target" "brew could not remove it; see $LOG_FILE" ;;
    apt) run $SUDO apt-get remove -y "$target" && { ok "$target" "removed"; done_item "$part" "$kind" "$target"; } || fail "$target" "apt-get could not remove it" ;;
    homebrew) HOMEBREW_NOTE="$target"; done_item "$part" "$kind" "$target" ;;
    pkgdir|clt) # installed for the whole Mac: needs the password
      if [ ! -e "$target" ]; then done_item "$part" "$kind" "$target"; continue; fi
      if [ -n "$FAKE" ]; then echo "would run: $SUDO rm -rf $target" >> "$LOG_FILE"; rm -rf "$target"; ok "$target" "removed"; done_item "$part" "$kind" "$target"
      elif $SUDO rm -rf "$target" >> "$LOG_FILE" 2>&1; then ok "$target" "removed"; done_item "$part" "$kind" "$target"
      else fail "$target" "could not remove it"; fi ;;
    dir|file|pack)
      if [ ! -e "$target" ] && [ ! -L "$target" ]; then done_item "$part" "$kind" "$target"; continue; fi
      if rm -rf "$target" 2>>"$LOG_FILE"; then ok "$target" "removed"; done_item "$part" "$kind" "$target"
      else fail "$target" "could not remove it (is a program from it still open?)"; fi ;;
  esac
done <<EOF
$TODO
EOF
# a folder the setup put on PATH that is empty now (uv's ~/.local/bin once uv and uvx are gone; Windows VM test
# 2026-11-15: it stayed, and so did its PATH entry): rmdir removes only an empty folder, and only one the setup made
# itself (a 'pathdir' record, since 2026-11-16): an empty folder the student already had stays (d-c97c73)
if [ "$DRY_RUN" = 0 ]; then while IFS="$TAB" read -r part kind target; do
  [ "$kind" = pathdir ] || continue
  [ -d "$target" ] && rmdir "$target" 2>/dev/null && echo "removed the empty folder $target" >> "$LOG_FILE"
  [ -e "$target" ] || done_item "$part" "$kind" "$target"   # gone: its record goes too
done <<EOF
$TODO
EOF
fi
# PATH lines the setup added to the shell start-up files, whose folders are gone now
gone=""; while IFS="$TAB" read -r part kind target; do
  [ "$kind" = path ] && [ ! -d "$target" ] && { gone="$gone
$target"; done_item "$part" "$kind" "$target"; }
done <<EOF
$ITEMS
EOF
if [ -n "$(printf '%s' "$gone" | tr -d '\n')" ] && [ "$DRY_RUN" = 0 ]; then
  for f in "$HOME/.zprofile" "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile" "$HOME/.bashrc"; do
    [ -f "$f" ] || continue
    cp "$f" "$f.metascience-backup"
    printf '%s\n' "$gone" | awk -v F="$f" 'NF { want["export PATH=\"" $0 ":$PATH\"  # added by MetaScience setup"] = 1 }
      END { while ((getline line < F) > 0) if (!(line in want)) print line }' > "$f.tmp" && mv "$f.tmp" "$f"
  done
  ok "PATH" "the lines the setup had added for removed folders were taken out of the shell start-up files"
fi
# a shell start-up file the setup itself created (it was not there before): removed once it holds nothing more, with
# the copy made above (real Macs 2026-12-04: an empty ~/.zprofile stayed); a file with any other line stays
if [ "$DRY_RUN" = 0 ]; then while IFS="$TAB" read -r part kind target; do
  [ "$kind" = rcfile ] || continue
  if [ -f "$target" ] && [ -z "$(tr -d ' \t\r\n' < "$target")" ]; then rm -f "$target" "$target.metascience-backup"; echo "removed the empty $target" >> "$LOG_FILE"; fi
  done_item "$part" "$kind" "$target"   # kept with the student's own lines: theirs now, so no longer in the record
done <<EOF
$TODO
EOF
fi
renviron_cleanup() { # $1 = the .Renviron file. lib/fix_pandoc.R adds two lines (its marker, then PATH="<Quarto's pandoc
  # folder>:${PATH}") so R uses Quarto's pandoc; once that folder is gone the lines point nowhere and go (d-3c7627)
  local f="$1" mk="# MetaScience setup: R uses Quarto's pandoc (the first pandoc on PATH is broken for this account)" dir
  [ -f "$f" ] && grep -qxF "$mk" "$f" || return 1
  dir="$(awk -v M="$mk" 'p { if ($0 ~ /^PATH="/) { s = substr($0, 7); sub(/:.*/, "", s); print s }; exit } $0 == M { p = 1 }' "$f")"
  [ -n "$dir" ] && [ -d "$dir" ] && return 1
  [ "$DRY_RUN" = 1 ] && { say "  [dry-run] take the setup's pandoc line out of $f"; return 0; }
  cp "$f" "$f.metascience-backup"
  awk -v M="$mk" 'skip { skip = 0; if ($0 ~ /^PATH="/) next } $0 == M { skip = 1; next } { print }' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  ok "R settings" "the setup's pandoc line was taken out of $f (a copy is in $f.metascience-backup)"
}
renviron_cleanup "$HOME/.Renviron" || true
[ -n "$HOMEBREW_NOTE" ] && say "  Homebrew ($HOMEBREW_NOTE) was installed by the setup and is left in place: other programs may use it. To remove it, see https://docs.brew.sh/FAQ#how-do-i-uninstall-homebrew"

# ---- the pack's OpenCode add-on in a kept course folder (d-eaab8c) ----------------------------------------------
# With the setup's OpenCode removed, the add-on file the pack put in the course folder goes too (only when unchanged:
# the same as the pack's copy), so another OpenCode that opens the folder later does not run it.
if [ "$ADDON_SAME" = 1 ] && [ "$REMOVE_COURSE_NOW" != 1 ] \
   && printf '%s\n' "$DONE" | awk -F'\t' '$1 == "core" && $2 == "dir" && $3 ~ /\/\.opencode\/?$/ { f = 1 } END { exit !f }'; then
  if [ "$DRY_RUN" = 1 ]; then say "  [dry-run] remove $ADDON"
  else rm -f "$ADDON" "$ADDON.bak"; rmdir "$ADDON_DIR/.opencode/plugins" "$ADDON_DIR/.opencode" 2>/dev/null; ok "OpenCode add-on in your course folder" "removed"; fi
fi

# ---- keep the record true ------------------------------------------------------------------------------------
if [ "$DRY_RUN" = 0 ]; then
  LEFT="$(printf '%s\n' "$ITEMS" | grep -v '^[[:space:]]*$' | grep -vxF -f <(printf '%s\n' "$DONE" | grep -v '^[[:space:]]*$') 2>/dev/null)"
  [ -z "$(printf '%s' "$DONE" | tr -d '\n')" ] && LEFT="$(printf '%s\n' "$ITEMS" | grep -v '^[[:space:]]*$')"
  [ "$KEEP_PACK" = 1 ] || LEFT="$(printf '%s\n' "$LEFT" | grep -v "^core${TAB}\(pack\|launchd\|cron\)${TAB}" | grep -v '^[[:space:]]*$')"   # the setup adds those itself
  case " $CHOSEN " in *" core "*) AI_GONE=1 ;; *) AI_GONE=0 ;; esac
  if [ "$AI_GONE" = 1 ] && [ -z "$(printf '%s\n' "$LEFT" | grep -v "^course$TAB")" ]; then
    rm -rf "$STATE_DIR"          # nothing of the setup is left (a kept course folder needs no record)
  elif [ -d "$STATE_DIR" ]; then
    if [ -n "$LEFT" ]; then printf '%s\n' "$LEFT" > "$RECORD"; else rm -f "$RECORD"; fi
    # a removed part must not come back with the next update or the next run of the setup
    if [ -f "$STATE_DIR/parts.txt" ]; then
      words="$(cat "$STATE_DIR/parts.txt")"
      case " $(echo $words) " in *" all "*) words="$words r rstudio quarto python node vscode web codex claude" ;; esac   # "all": each part
      keep=""; for p in $words; do
        case " $CHOSEN " in *" $p "*) continue ;; esac
        case " $keep " in *" $p "*) continue ;; esac
        [ "$p" = none ] || [ "$p" = all ] && continue
        [ "$p" = rstudio ] && case " $CHOSEN " in *" r "*) continue ;; esac
        keep="$keep $p"; done
      keep="${keep# }"; printf '%s\n' "${keep:-none}" > "$STATE_DIR/parts.txt"
    fi
  fi
fi
say ""
if [ "$FAILED" != 0 ]; then say "Some things could not be removed (see the FAIL lines). Log: $LOG_FILE"; exit 1; fi
say "Done."; exit 0
