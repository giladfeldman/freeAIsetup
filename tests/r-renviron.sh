#!/bin/bash
# lib/fix_pandoc.R when its line from an earlier Quarto is already in ~/.Renviron: the line is written again with the folder
# that works, the student's own lines stay, a copy is kept; lib/fix_rlib.R says so when it cannot make its folder.
# Needs R; HOME is a scratch folder; offline.   bash tests/r-renviron.sh [repo folder]
S="${1:-$(cd "$(dirname "$0")/.." && pwd)}"; W="$(mktemp -d)"; export HOME="$W/home"; mkdir -p "$HOME" "$W/broken" "$W/quarto/tools" "$W/noexec"
pass=0; failn=0; check() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; failn=$((failn+1)); fi; }
[ "$(uname -s)" = Darwin ] || [ "$(uname -s)" = Linux ] || { echo "Mac and Linux only (the stand-in pandoc is a shell script)"; exit 2; }
command -v Rscript >/dev/null || { echo "R is not here"; exit 2; }
printf '#!/bin/sh\nexit 1\n' > "$W/broken/pandoc"; printf '#!/bin/sh\necho "pandoc 3.8"\n' > "$W/quarto/tools/pandoc"; chmod +x "$W/broken/pandoc" "$W/quarto/tools/pandoc"
M="# MetaScience setup: R uses Quarto's pandoc (the first pandoc on PATH is broken for this account)"; fix() { PATH="$W/broken:$PATH" Rscript --no-environ "$S/lib/fix_pandoc.R" "$W/quarto" 2>&1; }
printf 'MINE=1\n' > "$HOME/.Renviron"; o="$(fix)"; check "first time: FIXED and the line names the working folder" 'case "$o" in FIXED*) grep -qF "$W/quarto/tools:" "$HOME/.Renviron" ;; *) false ;; esac'
printf 'MINE=1\n%s\nPATH="/gone/quarto/tools:${PATH}"\nALSO=2\n' "$M" > "$HOME/.Renviron"; o="$(fix)"
check "an old line: FIXED only because the line was written again" 'case "$o" in FIXED*) grep -qF "$W/quarto/tools:" "$HOME/.Renviron" && ! grep -q "/gone/" "$HOME/.Renviron" ;; *) false ;; esac'
check "the student's own lines stay, once" '[ "$(grep -c "^MINE=1$\|^ALSO=2$" "$HOME/.Renviron")" = 2 ] && [ "$(wc -l < "$HOME/.Renviron")" = 4 ]'
check "a copy of the file before is kept" 'grep -q "/gone/" "$HOME/.Renviron.metascience-backup"'
rm -f "$HOME/.Renviron"; : > "$W/file"; o="$(R_LIBS_USER="$W/bibliothèque" Rscript --no-environ "$S/lib/fix_rlib.R" "$W/file" 2>&1)"; check "fix_rlib: a folder that cannot be made is FAIL, not FIXED" 'case "$o" in FAIL*) [ ! -e "$HOME/.Renviron" ] ;; *) false ;; esac'
echo "r-renviron.sh: $pass passed, $failn failed"; [ "$failn" = 0 ]
