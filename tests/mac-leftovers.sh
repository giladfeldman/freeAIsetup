#!/bin/bash
# A failed unpack or copy on the Mac (Node.js into ~/.local/share, RStudio and VS Code into Applications, the OpenCode
# app) can leave its folder whole or in part; one this run made is recorded so the uninstall removes it (d-20dfad, the
# Mac half of Windows' Record-Leftover). Offline: the helper runs on scratch folders; the install sites are checked in
# the source, since their downloads cannot run here (a source check, labelled so).
#   bash tests/mac-leftovers.sh [<folder with setup-mac.sh>]   (another folder = the old code)
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
S="$ROOT/setup-mac.sh"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1"; fi; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
T="$(printf '\t')"
{ sed -n '/^record_install() {/,/^}/p' "$S"; sed -n '/^record_leftover() {/,/; }$/p' "$S"; } > "$W/f.sh"
check "setup-mac.sh defines record_leftover" "grep -q '^record_leftover() {' \"$S\""
(
  STATE_DIR="$W/state"; DRY_RUN=0; LOG_FILE="$W/log"
  . "$W/f.sh"
  mkdir -p "$W/new.app" "$W/old.app"
  record_leftover rstudio pkgdir "$W/new.app" 0
  record_leftover rstudio pkgdir "$W/old.app" 1
  record_leftover rstudio pkgdir "$W/missing.app" 0
  ln -s "$W/nowhere" "$W/link" 2>/dev/null || mkdir "$W/link"; record_leftover node file "$W/link" 0
  DRY_RUN=1; mkdir -p "$W/dry.app"; record_leftover rstudio pkgdir "$W/dry.app" 0
) > "$W/out" 2>&1
R="$W/state/installed.tsv"
check "a folder this run made is recorded" "grep -qxF \"rstudio${T}pkgdir${T}$W/new.app\" \"$R\""
check "a folder that was there before is not recorded" "! grep -qF 'old.app' \"$R\""
check "a folder that does not exist is not recorded" "! grep -qF 'missing.app' \"$R\""
check "a broken link this run made is recorded" "grep -qxF \"node${T}file${T}$W/link\" \"$R\""
check "a dry run records nothing" "! grep -qF 'dry.app' \"$R\""
check "the log says what was recorded" "grep -q 'recorded, so the uninstall removes it' \"$W/log\""
# the sites (source check): each failure branch records what it may have left
check "Node.js: a failed unpack records its folder" "grep -q 'record_leftover node dir \"\$nd\"' \"$S\""
check "Node.js: a failed unpack records its link" "grep -q 'record_leftover node file \"\$HOME/.local/share/node\"' \"$S\""
check "RStudio: a failed copy into Applications records it" "grep -q 'record_leftover rstudio pkgdir /Applications/RStudio.app' \"$S\""
check "RStudio: success needs the copy to have worked, not only the folder" "grep -q 'run \$SUDO ditto \"\$t/mnt/RStudio.app\" /Applications/RStudio.app && rok=1' \"$S\""
check "VS Code (direct): a failed copy records it" "grep -q 'record_leftover vscode pkgdir \"/Applications/Visual Studio Code.app\" \"\$vdhad\"' \"$S\""
check "OpenCode app: a failed replace records the new copy" "grep -q 'record_leftover core dir \"\$dest/.opencode-new.app\"' \"$S\""
check "OpenCode app: a failed copy into Applications records it" "grep -q 'record_leftover core dir \"/Applications/\$(basename \"\$found\")\"' \"$S\""
check "OpenCode app: a failed copy into the personal Applications records it" "grep -q 'record_leftover core dir \"\$HOME/Applications/\$(basename \"\$found\")\"' \"$S\""
check "R (CRAN package): a failed install records what it left, when there was no R" "grep -q 'record_leftover r pkgdir /Library/Frameworks/R.framework \"\$rfw0\"' \"$S\""
check "Quarto (package): a failed install records what it left" "grep -q 'record_leftover quarto pkgdir /Applications/quarto \"\$qp0\"' \"$S\""
for c in "r cask r" "quarto cask quarto" "rstudio cask rstudio" "vscode cask visual-studio-code"; do
  set -- $c
  check "brew cask $3: a failed install that brew still lists is recorded" "grep -q 'brew_had --cask $3 && record_install $1 cask $3; ' \"$S\""
done
echo "RESULT pass=$pass fail=$fail"
[ "$fail" = 0 ]
