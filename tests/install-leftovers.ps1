# A direct install that fails or runs out of time can leave its folder behind, whole or in part (VM 2026-12-04: the
# OpenCode app's installer was cut off after 10 minutes and left 0.34 GB that the uninstall did not know of). Each
# direct installer of setup-windows.ps1 is run with stand-ins (download, installer, unzip) in a scratch profile:
#   a. the installer fails and leaves a new folder -> the folder is recorded, so the uninstall removes it
#   b. the same, but the folder was there before the setup -> not recorded (it is not this setup's)
#   c. the install works -> the function records nothing itself (the install loop records the finished install)
# plus a check that every direct installer which unpacks or installs into a folder handles a failure this way.
# Nothing is downloaded or installed.   powershell -ExecutionPolicy Bypass -File tests\install-leftovers.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$Setup = Join-Path $root 'setup-windows.ps1'
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }
$tokens = $null; $errs = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($Setup, [ref]$tokens, [ref]$errs)
Check 'setup-windows.ps1 parses' ($errs.Count -eq 0) ($errs | Out-String)
$names = 'Record-Install', 'Record-Leftover', 'Was-There', 'Install-QuartoDirect', 'Install-QuartoFromRStudio', 'Install-RStudioDirect',
         'Install-VSCodeDirect', 'Install-GitDirect', 'Install-RDirect', 'Plain-Path', 'Plain-Arg'
# lifted by name in this form, so tests\lifted-helpers.ps1 checks that every setup function they call is here too
$defs = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $names -contains $a.Name }, $true))
$lib = ($defs | ForEach-Object { $_.Extent.Text }) -join "`n"
# every function of the setup, for the class check at the end
$fns = @{}
foreach ($f in $ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $fns[$f.Name] = $f.Extent.Text }

# What each installer leaves when it works: the file the function looks for
$done = @{ Quarto = 'bin\quarto.exe'; RStudio = 'rstudio.exe'; 'Microsoft VS Code' = 'bin\code.cmd'; MinGit = 'cmd\git.exe' }
$cases = @(
  @{ fn = 'Install-QuartoDirect';      dir = 'Programs\Quarto';            rec = "quarto`tdir" },
  @{ fn = 'Install-QuartoFromRStudio'; dir = 'Programs\Quarto';            rec = "quarto`tdir" },
  @{ fn = 'Install-RStudioDirect';     dir = 'Programs\RStudio';           rec = "rstudio`tdir" },
  @{ fn = 'Install-VSCodeDirect';      dir = 'Programs\Microsoft VS Code'; rec = "vscode`tinno" },
  @{ fn = 'Install-GitDirect';         dir = 'Programs\MinGit';            rec = "core`tdir" },
  @{ fn = 'Install-RDirect';           dir = 'Programs\R\R-4.6.2';         rec = "r`tinno" })
$work = Join-Path $env:TEMP ("ms-left-{0}" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force $work | Out-Null
try {
  function Run-One($fn, $mode, [switch]$Before, $RunMode = 'first') {
    # $mode: 'fail' (the installer or unzip stops with a partial folder) or 'ok' (it finishes)
    $c = Join-Path $work ("$fn-$mode-$([int][bool]$Before)")
    New-Item -ItemType Directory -Force (Join-Path $c 'local\Programs'), (Join-Path $c 'temp'), (Join-Path $c 'state') | Out-Null
    $s = Join-Path $c 'step.ps1'
    Set-Content -LiteralPath $s -Encoding UTF8 -Value @"
`$ErrorActionPreference = 'Continue'
`$env:LOCALAPPDATA = '$c\local'; `$env:TEMP = '$c\temp'; `$env:PROCESSOR_ARCHITECTURE = 'AMD64'
`$StateDir = '$c\state'; `$LogFile = '$c\setup.log'; `$DryRun = `$false; `$script:Blocked = @('github.com'); `$script:Cran = 'https://cran.invalid'
`$script:RunStart = (Get-Date).AddMinutes(-1); `$mode = '$mode'; `$script:RunMode = '$RunMode'
`$done = @{ Quarto = 'bin\quarto.exe'; RStudio = 'rstudio.exe'; 'Microsoft VS Code' = 'bin\code.cmd'; MinGit = 'cmd\git.exe' }
function Log(`$t) { Add-Content -LiteralPath `$LogFile -Value "`$t" }
function Say(`$t) { Log `$t }
function Ok(`$i, `$d = '') { Log "OK `$i `$d" }; function Warn(`$i, `$d = '') { Log "WARN `$i `$d" }; function Fail(`$i, `$d = '') { Log "FAIL `$i `$d" }
function Download(`$url, `$dest) { Set-Content -LiteralPath `$dest -Value 'x'; `$true }
function Signed-By(`$file, `$name) { `$true }
function Not-Signed(`$name, `$file, `$label = `$name) { Log "NOT SIGNED `$file" }
function Find-Tool(`$t) { `$null }; function Tool-Def(`$n) { @{ name = `$n } }
function RStudio-ZipUrls { @('https://download.invalid/rstudio.zip') }
function Invoke-WebRequest { param(`$Uri, [switch]`$UseBasicParsing, `$UserAgent, `$TimeoutSec) if ("`$Uri" -like '*npmmirror*git-for-windows/') { return @{ Content = '[{"name":"v2.50.0.windows.1/","url":"https://registry.npmmirror.invalid/v2.50.0.windows.1/"}]' } }
  if ("`$Uri" -like '*npmmirror*') { return @{ Content = '[{"name":"MinGit-2.50.0-64-bit.zip","url":"https://m.invalid/MinGit-2.50.0-64-bit.zip"}]' } }; throw 'offline (test)' }
function Leave(`$dest) {   # the folder an installer or unzip leaves: part of it, or all of it
  New-Item -ItemType Directory -Force `$dest | Out-Null; Set-Content -LiteralPath (Join-Path `$dest 'partial.txt') -Value 'x'
  if (`$mode -eq 'ok') { `$leaf = Split-Path -Leaf `$dest; if (`$leaf -like 'R-*') { `$f = Join-Path `$dest 'bin\Rscript.exe' } else { `$f = Join-Path `$dest `$done[`$leaf] }
    New-Item -ItemType Directory -Force (Split-Path -Parent `$f) | Out-Null; Set-Content -LiteralPath `$f -Value 'x' }
}
function Run-Native(`$exe, [string[]]`$argList, `$timeoutSec = 1800) {
  Add-Content -LiteralPath '$c\runs.txt' -Value ("`$exe " + (`$argList -join ' '))
  `$i = [array]::IndexOf(`$argList, '-C'); `$d = `$null
  if (`$i -ge 0) { `$d = `$argList[`$i + 1].Trim('"') } elseif (`$argList -match '^/DIR=') { `$d = ((`$argList -match '^/DIR=')[0] -replace '^/DIR=', '').Trim('"') }
  elseif (`$exe -like '*VSCodeUserSetup*') { `$d = Join-Path `$env:LOCALAPPDATA 'Programs\Microsoft VS Code' }
  if (`$d) { Leave `$d }
  if (`$mode -eq 'ok') { 0 } else { 124 }
}
function Expand-Archive { param(`$LiteralPath, `$DestinationPath, [switch]`$Force) Leave `$DestinationPath; if (`$mode -ne 'ok') { throw 'unpack stopped (test)' } }
$lib
`$r = $fn
"returned=`$([bool]`$r)"
"@
    if ($Before) { $d = Join-Path $c ('local\' + $script:case.dir); New-Item -ItemType Directory -Force $d | Out-Null }
    # an error inside the step (e.g. a setup function the list above lacks) shows in the output and fails the checks,
    # instead of stopping this test with no RESULT line
    $ErrorActionPreference = 'Continue'
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $s 2>&1 | Out-String
    $ErrorActionPreference = 'Stop'
    @{ out = $out; dir = (Join-Path $c ('local\' + $script:case.dir))
       rec = @(if (Test-Path (Join-Path $c 'state\installed.tsv')) { Get-Content -LiteralPath (Join-Path $c 'state\installed.tsv') -Encoding UTF8 })
       log = $(if (Test-Path (Join-Path $c 'setup.log')) { Get-Content -LiteralPath (Join-Path $c 'setup.log') -Raw } else { '' }) }
  }
  foreach ($script:case in $cases) {
    $fn = $case.fn
    if (-not $fns[$fn]) { Check "$fn is in setup-windows.ps1" $false; continue }
    $r = Run-One $fn 'fail'
    $want = "$($case.rec)`t$($r.dir)"
    Check "$fn a. fails, leaves a new folder: recorded ($($case.rec -replace "`t", ' '))" (($r.rec -contains $want) -and $r.out -match 'returned=False') "rec: $($r.rec -join ' | ') out: $($r.out)"
    $r = Run-One $fn 'fail' -Before
    Check "$fn b. fails, the folder was there before: not recorded" (($r.rec.Count -eq 0) -and $r.out -match 'returned=False') "rec: $($r.rec -join ' | ') out: $($r.out)"
    # d. an earlier run of this setup failed and left the folder half-finished: a new failure records it (d-37c8cf)
    $r = Run-One $fn 'fail' -Before -RunMode 'rerun'
    Check "$fn d. fails, a half-finished folder from an earlier run: recorded" (($r.rec -contains "$($case.rec)`t$($r.dir)") -and $r.out -match 'returned=False') "rec: $($r.rec -join ' | ') out: $($r.out)"
    $r = Run-One $fn 'ok'
    Check "$fn c. works: returns it, records nothing itself" (($r.rec.Count -eq 0) -and $r.out -match 'returned=True') "rec: $($r.rec -join ' | ') out: $($r.out)"
  }

  # every direct installer that unpacks or installs into a folder, now and later, handles a failure this way
  # (Install-NodeDirect is exempt: it unpacks in a temporary folder and moves the finished folder in one step)
  $direct = @($fns.Keys | Where-Object { $_ -like 'Install-*' -and $fns[$_] -match 'Expand-Archive -LiteralPath \$zip -DestinationPath \$dest|Run-Native \$tar |Run-Native \$exe ' } | Sort-Object)
  Check 'direct installers found (at least the six above)' ($direct.Count -ge 6) ($direct -join ', ')
  foreach ($d in $direct) {
    if ($d -eq 'Install-NodeDirect') { continue }
    Check "$d records a folder a failed install left" ($fns[$d] -match 'Record-Leftover ') ''
  }
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
"RESULT pass=$pass fail=$fail"
exit $fail
