# The uninstallers take lib/fix_pandoc.R's two lines out of R's .Renviron once Quarto's pandoc folder is gone, and
# leave them while it is there; the student's own lines always stay (d-3c7627). Both uninstallers: the Windows one
# lifted here, the Mac one run through bash (Git Bash) with the same cases.
#   powershell -ExecutionPolicy Bypass -File tests\renviron.ps1 [-Root <folder>]
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$pass = 0; $fail = 0
function Check($name, $ok, $detail = '') { if ($ok) { $script:pass++ } else { $script:fail++; "FAIL $name  $detail" } }
$mk = "# MetaScience setup: R uses Quarto's pandoc (the first pandoc on PATH is broken for this account)"
$w = Join-Path ([IO.Path]::GetTempPath()) ("renv-" + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory $w | Out-Null
try {
  # ---- Windows uninstaller
  $t = $null; $e = $null
  $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'lib\uninstall-windows.ps1'), [ref]$t, [ref]$e)
  $f = $ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Remove-RenvironLine' }, $true)
  Check 'Windows uninstaller has Remove-RenvironLine' ($f.Count -eq 1)
  if ($f.Count -eq 1) {
    Invoke-Expression ($f[0].Extent.Text -replace '^\s*function\s+', 'function global:')
    function global:Ok($a, $b) {}; function global:Say($a) {}; $global:DryRun = $false
    $pd = Join-Path $w 'quarto\bin\tools'; New-Item -ItemType Directory -Force $pd | Out-Null
    $own = @('R_LIBS_USER=D:/myR', 'MY_SETTING=1')
    $file = Join-Path $w '.Renviron'
    $write = { param($dir) [IO.File]::WriteAllLines($file, [string[]]($own + @('', $mk, ('PATH="{0};${{PATH}}"' -f ($dir -replace '\\', '/'))))) }
    & $write $pd; Remove-RenvironLine $file
    Check 'Windows: pandoc folder still there, lines stay' ((Get-Content -LiteralPath $file) -contains $mk)
    & $write (Join-Path $w 'gone\tools'); Remove-RenvironLine $file
    $after = @(Get-Content -LiteralPath $file)
    Check 'Windows: folder gone, marker and PATH line removed' (($after -notcontains $mk) -and -not ($after -match '^PATH=')) ($after -join '|')
    Check "Windows: the student's own lines stay" ($after -contains $own[0] -and $after -contains $own[1]) ($after -join '|')
    Check 'Windows: a backup copy is kept' (Test-Path -LiteralPath "$file.metascience-backup")
    [IO.File]::WriteAllLines($file, [string[]]$own); Remove-RenvironLine $file
    Check 'Windows: a file without the marker is left as it is' (-not (Compare-Object $own @(Get-Content -LiteralPath $file)))
    [IO.File]::WriteAllLines($file, [string[]]@($mk, ('PATH="{0};${{PATH}}"' -f ((Join-Path $w 'gone2') -replace '\\', '/')))); Remove-RenvironLine $file
    Check 'Windows: only the setup lines there: the file is left empty, not one blank line' ((Get-Item -LiteralPath $file).Length -eq 0) "$((Get-Item -LiteralPath $file).Length) bytes"
  }
  # ---- Mac uninstaller (its function, run by bash)
  # Git for Windows' bash by its install folder first: a PowerShell profile may leave it off PATH, and Windows' own
  # System32\bash.exe is the WSL launcher, not a bash this test can use
  $bash = @("$env:ProgramFiles\Git\bin\bash.exe", "${env:ProgramFiles(x86)}\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe") |
    Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
  if (-not $bash) { $bash = Get-Command bash -All -ErrorAction SilentlyContinue | Where-Object { $_.Source -notlike "$env:SystemRoot\*" } | Select-Object -First 1 -ExpandProperty Source }
  if (-not $bash) { Check 'bash found for the Mac part' $false 'no bash on PATH' } else {
    $sh = @'
set -u
R="$1"; WD="$(cygpath -u "$2" 2>/dev/null || printf %s "$2")"; DRY_RUN=0; ok() { :; }; say() { :; }
eval "$(sed -n '/^renviron_cleanup() {/,/^}/p' "$R/lib/uninstall-mac.sh")"
type renviron_cleanup >/dev/null 2>&1 || { echo "NOFUNC"; exit 0; }
mk="# MetaScience setup: R uses Quarto's pandoc (the first pandoc on PATH is broken for this account)"
mkdir -p "$WD/m/pandoc"; f="$WD/m/.Renviron"
printf 'R_LIBS_USER=~/myR\n\n%s\nPATH="%s:${PATH}"\n' "$mk" "$WD/m/pandoc" > "$f"; renviron_cleanup "$f"
grep -qxF "$mk" "$f" && echo KEPT-WHILE-THERE
printf 'R_LIBS_USER=~/myR\n\n%s\nPATH="%s:${PATH}"\n' "$mk" "$WD/m/gone" > "$f"; renviron_cleanup "$f"
grep -qxF "$mk" "$f" || grep -q '^PATH=' "$f" || echo REMOVED-WHEN-GONE
grep -qx 'R_LIBS_USER=~/myR' "$f" && echo OWN-KEPT
'@
    # a file, not a pipe: PowerShell pipes text to a program with $OutputEncoding, which can put a byte-order mark in
    # front, and bash then saw "\357\273\277set: command not found" and skipped "set -u" (d-b422b6)
    $shf = Join-Path $w 'renviron-mac.sh'
    [IO.File]::WriteAllText($shf, ($sh -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding $false))
    $out = (& $bash ($shf -replace '\\', '/') ($Root -replace '\\', '/') ($w -replace '\\', '/') 2>&1) -join ' '
    Check 'bash ran the snippet as written (no "command not found")' ($out -notmatch 'command not found') $out
    Check 'Mac uninstaller has renviron_cleanup' ($out -notmatch 'NOFUNC') $out
    Check 'Mac: pandoc folder still there, lines stay' ($out -match 'KEPT-WHILE-THERE') $out
    Check 'Mac: folder gone, lines removed' ($out -match 'REMOVED-WHEN-GONE') $out
    Check "Mac: the student's own line stays" ($out -match 'OWN-KEPT') $out
  }
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally { Remove-Item -Recurse -Force -LiteralPath $w -ErrorAction SilentlyContinue }
"renviron: $pass passed, $fail failed"
if ($fail) { exit 1 }
