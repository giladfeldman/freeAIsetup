#!/bin/bash
# Real-Mac checks of setup-mac.sh, run on GitHub's free macOS machines by .github/workflows/mac-real.yml (started by
# hand only). Each subcommand prints PASS/MISS lines and a RESULT line; the workflow keeps every file in $OUT.
#   bash tests/mac-real.sh prep            remove R, RStudio, Quarto and VS Code the machine came with (a fresh Mac's state)
#   bash tests/mac-real.sh snap <name>     list what is on this Mac now ($OUT/snap-<name>.txt)
#   bash tests/mac-real.sh record          every new thing after the setup is in installed.tsv, and every record is there
#   bash tests/mac-real.sh vscode          VS Code and its add-ons are there and recorded (before the VS Code uninstall)
#   bash tests/mac-real.sh vscode-gone     after --uninstall --components=vscode: VS Code and its add-ons gone, R kept
#   bash tests/mac-real.sh gone            after --uninstall --parts=all: every recorded thing gone, the Mac as before
#   bash tests/mac-real.sh gatekeeper      Gatekeeper's verdict on each download, read from the setup log
#   bash tests/mac-real.sh probes          R cask name (d-82e950) and macOS sed on broken bytes (d-27d232)
set -u
# prep and probes delete R, RStudio, Quarto and VS Code: only on GitHub's throwaway machines, never on a person's Mac
case "${1:-}" in prep|probes) [ "${GITHUB_ACTIONS:-}" = true ] || [ -n "${MS_REAL_TEST_ANYWAY:-}" ] || { echo "refused: '$1' removes programs; it runs only on GitHub's test machines"; exit 2; } ;; esac
OUT="${OUT:-$PWD/mac-real-out}"; mkdir -p "$OUT"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATE="$HOME/Library/Application Support/MetaScience"; T="$STATE/installed.tsv"
pass=0; miss=0
chk() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "MISS $1"; miss=$((miss+1)); fi; }
result() { echo "RESULT $1 pass=$pass miss=$miss"; [ "$miss" = 0 ]; }
glob_re() { printf '%s' "$1" | sed 's/[][\\^$.+?(){}|]/\\&/g; s/\*/.*/g'; }   # a * wildcard name as a regular expression
brew_on() { for p in /opt/homebrew/bin/brew /usr/local/bin/brew; do [ -x "$p" ] && { eval "$("$p" shellenv)"; return 0; }; done; return 1; }

# what can change on a Mac when software is added: one line per item, "<kind> <name>"
snap() {
  local d f
  { for d in /Applications "$HOME/Applications"; do [ -d "$d" ] && ls -1 "$d" | sed "s#^#app $d/#"; done
    ls -1 /Library/Frameworks/R.framework/Versions 2>/dev/null | sed 's#^#rver #'
    if brew_on; then brew list --formula -1 2>/dev/null | sed 's#^#brew #'; brew list --cask -1 2>/dev/null | sed 's#^#cask #'; fi
    for d in "$HOME/.local/bin" "$HOME/.local/share" "$HOME/.local/state" "$HOME/.config" "$HOME/.vscode/extensions" "$HOME/Library/Application Support" "$HOME/.opencode/bin"; do
      [ -d "$d" ] && ls -1A "$d" | sed "s#^#file $d/#"; done
    ls -1A "$HOME" | sed "s#^#file $HOME/#"
    for f in .zprofile .zshrc .bash_profile .bashrc .profile; do
      [ -f "$HOME/$f" ] && grep -n 'MetaScience setup' "$HOME/$f" | sed "s#^#pathline $f:#"; done
    for d in /Library/Frameworks/R.framework/Versions/Current/Resources/library "$HOME/Library/R"/*/library; do
      [ -d "$d" ] && ls -1 "$d" | sed "s#^#rpkg #"; done
    pkgutil --pkgs 2>/dev/null | sed 's#^#receipt #'
  } | sort -u
}
# noise a setup run leaves that no student would call an install (caches, logs, shell history, the runner's own files)
noise() { grep -vE "/(Library/Caches|Library/Logs|Library/Saved Application State|\.cache|\.npm|\.zsh_history|\.bash_history|\.zsh_sessions|\.lesshst|\.viminfo|\.Rhistory|\.wget-hsts|\.CFUserTextEncoding|\.Trash|Library/Preferences|Library/HTTPStorages|Library/Cookies|Library/WebKit)" ; }

case "${1:-}" in
  prep)
    set -x
    sudo rm -rf /Library/Frameworks/R.framework /Applications/R.app /Applications/RStudio.app /Applications/quarto "/Applications/Visual Studio Code.app"
    for p in $(pkgutil --pkgs | grep -iE 'r-project|quarto'); do sudo pkgutil --forget "$p"; done
    if brew_on; then brew uninstall --cask --force r r-app rstudio quarto visual-studio-code 2>/dev/null || true; fi
    rm -rf "$HOME/.vscode" "$HOME/Library/Application Support/Code" "$HOME/Library/R"
    sudo rm -f /usr/local/bin/R /usr/local/bin/Rscript /usr/local/bin/quarto /usr/local/bin/code
    set +x
    command -v R quarto code || echo "no R, quarto or code on PATH"
    sw_vers; uname -m; spctl --status || true
    ;;
  snap) snap > "$OUT/snap-$2.txt"; wc -l "$OUT/snap-$2.txt" ;;
  bash) echo "bash that runs the setup: $(command -v bash): $BASH_VERSION"; /bin/bash -c 'echo "/bin/bash: $BASH_VERSION"' ;;
  record)
    cp "$T" "$OUT/installed.tsv" 2>/dev/null
    chk "installed.tsv exists" "[ -s \"\$T\" ]"
    comm -13 "$OUT/snap-before.txt" "$OUT/snap-after.txt" | noise > "$OUT/new.txt"
    echo "--- new on this Mac after the setup ($(wc -l < "$OUT/new.txt") items)"; cat "$OUT/new.txt"
    echo "--- installed.tsv"; cat "$T" 2>/dev/null
    # each new thing must be a recorded target, sit under one, or be named by a recorded cask/formula/R package/add-on
    : > "$OUT/unrecorded.txt"
    # files a recorded Homebrew cask owns: brew lists only its own Caskroom copy (real Mac, 2026-12-04: R.app, quarto,
    # RStudio.app and VS Code read as unrecorded), so also the cask's app names in /Applications and the top folders of
    # every installer receipt its uninstall step names (a pkg cask's /Applications/R.app, /Applications/quarto)
    : > "$OUT/cask-files.txt"; : > "$OUT/cask-removal-only.txt"
    # Only what a cask INSTALLS counts as its own (app, binary, pkg, ... artifacts, and the receipts its uninstall step
    # names). A path its uninstall or zap step only names for removal (r-app: /usr/bin/R, /Library/Frameworks/R.Framework)
    # is not proof the cask made it, so a leftover there must not be hidden; those paths are listed instead (d-ed476e).
    if brew_on; then awk -F'\t' '$2=="cask" {print $3}' "$T" | while read -r c; do
      brew list --cask "$c" 2>/dev/null
      brew info --cask --json=v2 "$c" 2>/dev/null | /usr/bin/python3 -c '
import json, sys
REMOVAL = {"uninstall", "zap", "uninstall_preflight", "uninstall_postflight"}
def walk(x, key="", top=""):
    if isinstance(x, dict):
        for k, v in x.items(): walk(v, k, top or k)
    elif isinstance(x, list):
        for v in x: walk(v, key, top)
    elif isinstance(x, str):
        if key == "pkgutil": print("PKGUTIL\t" + x)   # the receipt of what the cask installed
        elif top in REMOVAL:
            if x.startswith("/") or x.endswith(".app"): print("REMOVAL\t" + x)
        elif key == "app" or x.endswith(".app"): print("APP\t" + x.split("/")[-1])
        elif x.startswith("/"): print("PATH\t" + x)
for c in json.load(sys.stdin).get("casks", []): walk(c.get("artifacts", []))' | while IFS="$(printf '\t')" read -r k v; do
        case "$k" in
          (APP) echo "/Applications/$v"; echo "$HOME/Applications/$v" ;;
          (PATH) echo "$v" ;;
          (REMOVAL) echo "$c: $v" >> "$OUT/cask-removal-only.txt" ;;
          # a cask names receipts with * wildcards (org.R-project*), not regular expressions (real Mac, 2026-12-04)
          (PKGUTIL) re="$(glob_re "$v")"; pkgutil --pkgs 2>/dev/null | grep -E "^($re)\$" | while read -r id; do
              loc="$(pkgutil --pkg-info "$id" 2>/dev/null | sed -n 's/^location: *//p')"; loc="/${loc#/}"; loc="${loc%/}"
              [ -n "$loc" ] && echo "$loc"   # the install folder itself (quarto's receipt lists files inside /Applications/quarto)
              pkgutil --files "$id" 2>/dev/null | awk -F/ 'NF<=2' | sed "s#^#$loc/#"; done ;;
        esac; done
    done > "$OUT/cask-files.txt"; fi
    echo "--- files and folders the recorded casks own: $(wc -l < "$OUT/cask-files.txt") lines"
    echo "--- paths the recorded casks name only for removal (not counted as theirs): $(wc -l < "$OUT/cask-removal-only.txt")"
    sed 's/^/    /' "$OUT/cask-removal-only.txt"
    r_recorded() { grep -qE "	(pkgdir	/Library/Frameworks/R.framework|cask	r)$" "$T"; }
    # the packages R's own installer put in (its receipt; 'translations' has no Priority line, real Mac 2026-12-04)
    pkgutil --pkgs 2>/dev/null | grep -E '^org\.R-project\.(.*\.)?R\.fw\.pkg$' | while read -r id; do
      pkgutil --files "$id" 2>/dev/null | sed -n 's#.*Resources/library/\([^/]*\)/DESCRIPTION$#\1#p'; done | sort -u > "$OUT/r-own-pkgs.txt"
    echo "--- packages R's installer put in: $(wc -l < "$OUT/r-own-pkgs.txt")"
    while IFS= read -r line; do
      kind="${line%% *}"; item="${line#* }"
      case "$kind" in
        # Homebrew renamed the R cask r -> r-app; "brew list/uninstall --cask r" still reach it (d-82e950)
        brew|cask) n="$item"; [ "$n" = r-app ] && n=r; awk -F'\t' -v n="$n" '($2=="brew"||$2=="cask") && $3==n {f=1} END {exit !f}' "$T" ;;
        # the packages that come with R itself go with R; the course packages are each recorded
        rpkg) awk -F'\t' -v n="$item" '$2=="rpkg" && $3==n {f=1} END {exit !f}' "$T" \
                || { r_recorded && grep -qxF "$item" "$OUT/r-own-pkgs.txt"; } \
                || { r_recorded && [ -f "/Library/Frameworks/R.framework/Versions/Current/Resources/library/$item/DESCRIPTION" ] \
                     && grep -qE '^Priority: (base|recommended)' "/Library/Frameworks/R.framework/Versions/Current/Resources/library/$item/DESCRIPTION"; } ;;
        rver) r_recorded ;;
        receipt) false ;;
        pathline) grep -qE "	path	" "$T" ;;
        *) case "$item" in "$HOME/.vscode/extensions/"*)
             e="$(basename "$item" | tr 'A-Z' 'a-z' | sed -E 's/-[0-9][0-9.]*(-[a-z0-9-]+)?$//')"
             awk -F'\t' -v n="$e" '$2=="vsext" && $3==n {f=1} END {exit !f}' "$T" || grep -qF "	$HOME/.vscode" "$T" ;;
           *) awk -F'\t' -v p="$item" '$2!="vsext" && $2!="rpkg" && $2!="path" && (p==$3 || index(p, $3"/")==1 || index($3, p"/")==1) {f=1} END {exit !f}' "$T" \
              || grep -qxF "${item#app }" "$OUT/cask-files.txt" || grep -qxF "$item" "$OUT/cask-files.txt" ;; esac ;;
      esac || echo "$line" >> "$OUT/unrecorded.txt"
    done < "$OUT/new.txt"
    # receipts: an installer package the setup ran is recorded through the folder it fills, not its receipt name
    grep -v '^receipt ' "$OUT/unrecorded.txt" > "$OUT/unrecorded-nr.txt" || true
    echo "--- receipts added (informational)"; grep '^receipt ' "$OUT/unrecorded.txt" || echo none
    echo "--- new and NOT in installed.tsv"; cat "$OUT/unrecorded-nr.txt"
    chk "every new thing on the Mac is in installed.tsv" "[ ! -s \"\$OUT/unrecorded-nr.txt\" ]"
    # and the other way: every recorded file or folder exists
    : > "$OUT/record-missing.txt"
    while IFS=$'\t' read -r part kind target; do
      # recorded before they exist, by design: sign-in folders the tools make at first sign-in, the setup's own
      # keys/state folders (made later by --keys and by OpenCode)
      case "$part:$kind:$target" in (web:*|codex:*|claude:*|core:dir:*/metascience) [ -e "$target" ] || echo "info: recorded ahead: $target"; continue ;; esac
      case "$kind" in dir|file|pkgdir|pathdir) [ -e "$target" ] || echo "$part $kind $target" >> "$OUT/record-missing.txt" ;; esac
    done < "$T"
    echo "--- recorded but not there"; cat "$OUT/record-missing.txt"
    chk "every recorded file or folder exists" "[ ! -s \"\$OUT/record-missing.txt\" ]"
    result record ;;
  vscode)
    app="/Applications/Visual Studio Code.app"; code="$app/Contents/Resources/app/bin/code"
    chk "VS Code app installed" "[ -d \"\$app\" ]"
    chk "VS Code recorded (cask on Apple chips, pkgdir on Intel)" "grep -qE '^vscode	(cask	visual-studio-code|pkgdir	/Applications/Visual Studio Code.app)$' \"\$T\""
    exts="$("$code" --list-extensions 2>/dev/null | tr 'A-Z' 'a-z')"; echo "add-ons: $exts" | tr '\n' ' '; echo
    chk "OpenCode add-on added" "printf '%s\n' \"\$exts\" | grep -qx sst-dev.opencode"
    chk "Python add-on added" "printf '%s\n' \"\$exts\" | grep -qx ms-python.python"
    chk "R add-on added" "printf '%s\n' \"\$exts\" | grep -qx reditorsupport.r"
    for e in sst-dev.opencode ms-python.python reditorsupport.r; do chk "$e recorded" "grep -qx 'vscode	vsext	$e' \"\$T\""; done
    # the OpenCode add-on's button opens a terminal and runs the opencode command: that command must start in a new shell
    oc="$(zsh -lc 'command -v opencode' 2>/dev/null)"; echo "opencode in a new Terminal: ${oc:-none}"
    chk "opencode starts in a new Terminal (what the OpenCode button runs)" "zsh -lc 'opencode --version' >/dev/null 2>&1"
    ls "$HOME/.vscode/extensions" > "$OUT/vscode-extensions.txt" 2>&1
    result vscode ;;
  vscode-gone)
    chk "VS Code app removed" "[ ! -d '/Applications/Visual Studio Code.app' ]"
    chk "VS Code add-ons folder removed" "! ls -d \"\$HOME\"/.vscode/extensions/sst-dev.opencode* >/dev/null 2>&1"
    chk "VS Code cask gone" "! { brew_on && brew list --cask visual-studio-code >/dev/null 2>&1; }"
    chk "no vscode lines left in installed.tsv" "! grep -q '^vscode	' \"\$T\""
    chk "R kept (only VS Code was chosen)" "[ -d /Library/Frameworks/R.framework ]"
    chk "OpenCode kept" "zsh -lc 'command -v opencode' >/dev/null 2>&1"
    result vscode-gone ;;
  gone)
    comm -13 "$OUT/snap-before.txt" "$OUT/snap-final.txt" | noise | grep -v '^receipt ' > "$OUT/left-all.txt"
    # kept on purpose: the uninstall's copy of a start-up file the student already had, before it took lines out
    grep -v '\.metascience-backup$' "$OUT/left-all.txt" > "$OUT/left.txt"; grep '\.metascience-backup$' "$OUT/left-all.txt" || true
    echo "--- still on the Mac after --uninstall --parts=all (not there before the setup)"; cat "$OUT/left.txt"
    chk "the uninstall left nothing the setup added" "[ ! -s \"\$OUT/left.txt\" ]"
    comm -23 "$OUT/snap-before.txt" "$OUT/snap-final.txt" | noise > "$OUT/lost.txt"
    echo "--- there before the setup and gone now"; cat "$OUT/lost.txt"
    chk "the uninstall removed nothing that was there before" "[ ! -s \"\$OUT/lost.txt\" ]"
    chk "installed.tsv gone or empty" "[ ! -s \"\$T\" ]"
    result gone ;;
  gatekeeper)
    spctl --status || true
    grep -h 'Gatekeeper check' "${TMPDIR:-/tmp}"/metascience-setup-*.log > "$OUT/gatekeeper.txt" 2>/dev/null || true
    echo "--- Gatekeeper verdicts recorded by the setup"; cat "$OUT/gatekeeper.txt"
    # a control: an app with no signature must be rejected, or a verdict means nothing on this machine
    c="$(mktemp -d)/Unsigned.app"; mkdir -p "$c/Contents/MacOS"; printf '#!/bin/sh\necho hi\n' > "$c/Contents/MacOS/Unsigned"; chmod +x "$c/Contents/MacOS/Unsigned"
    printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Unsigned</string><key>CFBundleIdentifier</key><string>org.example.unsigned</string></dict></plist>' > "$c/Contents/Info.plist"
    out="$(spctl --assess --type execute -v "$c" 2>&1)"; rc=$?; echo "control (unsigned app): exit $rc: $out"
    chk "control: an unsigned app is rejected (exit 3)" "[ $rc = 3 ]"
    sed -n 's/.*of \(.*\): exit \([0-9]*\): \(.*\)/\2 \1 \3/p' "$OUT/gatekeeper.txt" > "$OUT/gk-verdicts.txt"
    if [ "$(uname -m)" = x86_64 ]; then chk "the setup recorded a verdict for R, Quarto, RStudio and VS Code" "[ \"\$(grep -cE 'R-.*pkg|quarto-.*pkg|RStudio.app|Visual Studio Code.app' \"\$OUT/gk-verdicts.txt\")\" -ge 4 ]"
    else echo "Apple chip: the setup installs these with Homebrew casks (no direct download, no verdict expected)"; fi
    chk "every real download was accepted (exit 0)" "! grep -qv '^0 ' \"\$OUT/gk-verdicts.txt\""
    result gatekeeper ;;
  probes)
    # d-82e950: Homebrew renamed the R cask r -> r-app; brew_had --cask r decides whether R is recorded as the setup's own
    if brew_on; then
      brew uninstall --cask --force r r-app >/dev/null 2>&1
      brew list --cask r >/dev/null 2>&1; b0=$?
      brew install --cask r > "$OUT/brew-r.txt" 2>&1; echo "brew install --cask r: exit $?"; tail -5 "$OUT/brew-r.txt"
      brew list --cask r >/dev/null 2>&1; b1=$?; brew list --cask r-app >/dev/null 2>&1; b2=$?
      echo "brew list --cask r before install: $b0; after: $b1; brew list --cask r-app after: $b2"
      chk "brew list --cask r: no before the install" "[ $b0 != 0 ]"
      chk "brew list --cask r finds the renamed cask r-app after the install" "[ $b1 = 0 ]"
      brew uninstall --cask r > /dev/null 2>&1; brew list --cask r-app >/dev/null 2>&1; b3=$?
      chk "brew uninstall --cask r removes r-app" "[ $b3 != 0 ]"
    else echo "no Homebrew on this machine: R cask probe not run"; fi
    # d-27d232: macOS's own sed on a log with bytes that are not valid text, in a student's UTF-8 language setting
    printf 'first line\n\xff\xfe broken \xe9t\xe9 /Users/someone/x\nlast line\n' > "$OUT/bytes.log"
    n="$(LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 /usr/bin/sed -e 's#x#y#' "$OUT/bytes.log" 2>"$OUT/sed-err.txt" | wc -l | tr -d ' ')"; e=$?
    echo "control: /usr/bin/sed in UTF-8 gave $n of 3 lines: $(cat "$OUT/sed-err.txt")"
    chk "control: macOS sed in UTF-8 stops at the broken bytes (the bug this guards against)" "[ \"$n\" -lt 3 ] || [ -s \"\$OUT/sed-err.txt\" ]"
    n="$(LANG=en_US.UTF-8 LC_ALL=C /usr/bin/sed -e 's#x#y#' "$OUT/bytes.log" | wc -l | tr -d ' ')"
    chk "macOS sed with LC_ALL=C reads all 3 lines" "[ \"$n\" = 3 ]"
    # the real upload, from setup-mac.sh, to a stand-in log box on this Mac, in a student's UTF-8 setting
    ${PY:-python3} "$ROOT/tests/fake_logbox.py" 8765 "$OUT/logbox.jsonl" & lb=$!; sleep 2
    W="$(mktemp -d)"; sed -n '/^log_box_post() {/,/^send_result() {/p' "$ROOT/setup-mac.sh" | sed '$d' > "$W/f.sh"
    ( export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 MS_LOG_ENV=local; LOG_BOX=http://127.0.0.1:8765
      . "$W/f.sh"; have() { command -v "$1" >/dev/null 2>&1; }; say() { echo "$*"; }; report_file() { echo x; }
      PLATFORM=mac; COURSE_DIR="$W/none"; SETUP_VERSION=test; LOG_FILE="$OUT/bytes.log"; G= N= B=
      upload_log )
    kill $lb 2>/dev/null
    body="$(${PY:-python3} -c 'import json,sys; sys.stdout.buffer.write(json.loads(open(sys.argv[1],encoding="utf-8").readline())["body"].encode())' "$OUT/logbox.jsonl" 2>/dev/null)"
    printf '%s\n' "$body" > "$OUT/uploaded-body.txt"; echo "--- body the log box received"; cat "$OUT/uploaded-body.txt"
    chk "the uploaded log arrives whole (last line there)" "grep -q 'last line' \"\$OUT/uploaded-body.txt\""
    chk "the uploaded log has the user folder taken out" "! grep -q '/Users/someone' \"\$OUT/uploaded-body.txt\""
    # the unit tests of the same code, with this Mac's own sed
    bash "$ROOT/tests/names.sh" > "$OUT/names.txt" 2>&1; r=$?; cat "$OUT/names.txt"
    chk "tests/names.sh passes with macOS sed" "[ $r = 0 ]"
    result probes ;;
  *) sed -n '2,12p' "$0"; exit 2 ;;
esac
