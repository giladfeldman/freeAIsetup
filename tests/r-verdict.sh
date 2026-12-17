#!/usr/bin/env bash
# Mac twin of tests/r-verdict.ps1: lib/fix_pandoc.R answers with a verdict (OK / FIXED / FAIL) at the start of what it
# prints. The setup read it from R's output and R's warnings together, so a start-up warning printed first turned a
# working pandoc into "FAIL Pandoc for R" (production 2026-12-03, Windows). Each verdict, with and without a warning
# before it, and R that prints nothing. A fake Rscript stands in for R; no R needed.
#   bash tests/r-verdict.sh [<folder with setup-mac.sh>]   (another folder = the old code)
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1"; fi; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/kit/lib"
cat > "$W/bin/Rscript" <<'X'
#!/bin/sh
[ "${MS_FAKE_WARN:-0}" = 1 ] && echo "During startup - Warning messages: Setting LC_CTYPE failed" >&2
[ -n "${MS_FAKE_OUT:-}" ] && echo "$MS_FAKE_OUT"
exit "${MS_FAKE_EXIT:-0}"
X
printf '#!/bin/sh\n' > "$W/bin/quarto"; chmod +x "$W/bin/Rscript" "$W/bin/quarto"

run_case() { # $1 = what R prints, $2 = exit code, $3 = 1 for a warning first: prints the row the setup made
  ( PATH="$W/bin:/usr/bin:/bin"; LOG_FILE="$W/log.txt"; DRY_RUN=0; SCRIPT_DIR="$W/kit"
    MS_FAKE_OUT="$1"; MS_FAKE_EXIT="$2"; MS_FAKE_WARN="$3"; export MS_FAKE_OUT MS_FAKE_EXIT MS_FAKE_WARN
    ok() { echo "OK|$1|$2"; }; fail() { echo "FAIL|$1|$2"; }
    have() { command -v "$1" >/dev/null 2>&1; }
    is_tool() { have "$1"; }
    eval "$(sed -n '/^fix_pandoc() {/,/^}/p' "$ROOT/setup-mac.sh")"
    fix_pandoc )
}
for c in "OK pandoc works: /x/pandoc|0|OK|Pandoc for R|works" \
         "FIXED broken pandoc at /x; R now uses /q/pandoc|0|OK|Pandoc for R|a broken pandoc" \
         "FAIL the pandoc on PATH is broken|1|FAIL|Pandoc for R|FAIL the pandoc on PATH is broken" \
         "|1|FAIL|Pandoc for R|R gave no answer"; do
  out="${c%%|*}"; rest="${c#*|}"; code="${rest%%|*}"; want="${rest#*|}"
  for warn in 0 1; do
    : > "$W/log.txt"
    row="$(run_case "$out" "$code" "$warn")"
    label="verdict '${out%% *}', warning=$warn"
    case "$row" in "$want"*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL $label -> $want  (got: $row)" ;; esac
    if [ "$warn" = 1 ]; then
      check "$label : the warning is not in the row" 'case "$row" in *"During startup"*) false ;; *) true ;; esac'
      check "$label : the warning is in the log" 'grep -q "During startup" "$W/log.txt"'
    fi
  done
done
echo "RESULT pass=$pass fail=$fail"
exit "$fail"
