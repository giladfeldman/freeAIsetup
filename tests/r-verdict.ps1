# Our R helpers (lib/fix_pandoc.R, lib/fix_rlib.R) answer with a verdict at the start of what they print: OK, FIXED,
# SKIP or FAIL. The setup read that verdict from R's output and R's warnings together, so a start-up warning printed
# first turned a working pandoc into "FAIL Pandoc for R" (production 2026-12-03, Chinese Windows: "Rscript.exe : During
# startup - Warning messages"). Tested as a class: each verdict, each with and without a warning before it, and R that
# prints nothing. A fake Rscript stands in for R; no R needed.
#   powershell -ExecutionPolicy Bypass -File tests\r-verdict.ps1 [-Root <folder holding setup-windows.ps1>]
# (another -Root = the old code). Exit code = number of failures.
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Continue'
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name  $detail"; $script:fail++ } }
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'setup-windows.ps1'), [ref]$null, [ref]$null)
$code = (@($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in @('R-Verdict', 'Fix-Pandoc') }, $true)) |
  ForEach-Object { $_.Extent.Text }) -join "`n"
. ([scriptblock]::Create($code))

# stand-ins for the setup's own helpers
$script:rows = @(); $script:logged = @()
function Log($m) { $script:logged += "$m" }
function Ok($i, $d) { $script:rows += "OK|$i|$d" }
function Fail($i, $d) { $script:rows += "FAIL|$i|$d" }
function Have($n) { [bool](Get-Command $n -ErrorAction SilentlyContinue) }
$DryRun = $false; $LogFile = 'the log'

$work = Join-Path ([IO.Path]::GetTempPath()) ("ms-rverdict-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$bin = Join-Path $work 'bin'; $ScriptDir = Join-Path $work 'kit'
New-Item -ItemType Directory -Force -Path $bin, (Join-Path $ScriptDir 'lib') | Out-Null
Set-Content -LiteralPath (Join-Path $bin 'Rscript.cmd') -Encoding ASCII -Value @(
  '@echo off',
  'if "%MS_FAKE_WARN%"=="1" echo During startup - Warning messages: Setting LC_CTYPE failed 1>&2',
  'if not "%MS_FAKE_OUT%"=="" echo %MS_FAKE_OUT%',
  'exit /b %MS_FAKE_EXIT%')
Set-Content -LiteralPath (Join-Path $bin 'quarto.cmd') -Encoding ASCII -Value '@echo off'
$keepPath = $env:PATH
try {
  $env:PATH = "$bin;$env:PATH"
  $cases = @(
    @{ out = 'OK pandoc works: C:/x/pandoc.exe'; exit = 0; want = 'OK|Pandoc for R|works' },
    @{ out = 'FIXED broken pandoc at C:/x; R now uses C:/q/pandoc.exe'; exit = 0; want = 'OK|Pandoc for R|a broken pandoc' },
    @{ out = 'FAIL the pandoc on PATH is broken'; exit = 1; want = 'FAIL|Pandoc for R|FAIL the pandoc on PATH is broken' },
    @{ out = ''; exit = 1; want = 'FAIL|Pandoc for R|R gave no answer' })
  foreach ($c in $cases) {
    foreach ($warn in '0', '1') {
      $env:MS_FAKE_OUT = $c.out; $env:MS_FAKE_EXIT = "$($c.exit)"; $env:MS_FAKE_WARN = $warn
      $script:rows = @(); $script:logged = @()
      Fix-Pandoc
      $row = "$(@($script:rows)[0])"
      $label = "verdict '$(if ($c.out) { ($c.out -split ' ')[0] } else { 'none' })', $(if ($warn -eq '1') { 'after an R warning' } else { 'no warning' })"
      Check "$label -> $($c.want)" ($script:rows.Count -eq 1 -and $row.StartsWith($c.want)) $row
      if ($warn -eq '1') {
        Check "$label : the warning is not in the row" ($row -notmatch 'During startup') $row
        Check "$label : the warning is in the log" ((@($script:logged) -join "`n") -match 'During startup') (@($script:logged) -join ' / ')
      }
    }
  }
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  $env:PATH = $keepPath
  Remove-Item Env:\MS_FAKE_OUT, Env:\MS_FAKE_EXIT, Env:\MS_FAKE_WARN -ErrorAction SilentlyContinue
  if ($work -like '*ms-rverdict-*' -and (Test-Path -LiteralPath $work)) { Remove-Item -Recurse -Force -LiteralPath $work }
}
"RESULT pass=$pass fail=$fail"
exit $fail
