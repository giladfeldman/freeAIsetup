# OpenCode 2.x in setup-windows.ps1 (OpenCode's server refuses free models to OpenCode 1.x): the pinned version is a
# minimum, the command line goes to %USERPROFILE%\.opencode\bin (the only copy OpenCode's own updater recognises), the
# OpenCode 1.x of older setups (%LOCALAPPDATA%\Programs\opencode-cli) is removed with its PATH entry, and a desktop
# app older than the minimum is replaced.
#   A. the version reader, the comparison, the folder and the desktop decision, on their own
#   B. Install-OpenCode itself in a fresh PowerShell per case, with stand-in opencode.exe programs (built here, each
#      prints one version line) and scratch folders for this account's folders, PATH, records and downloads; the
#      real user PATH, registry and network are never touched (Get-UserPathRaw, Download, the desktop list and the
#      installer runs are stand-ins).
#   powershell -ExecutionPolicy Bypass -File tests\opencode-v2.ps1 [-Setup <setup-windows.ps1 to test>]
param([string]$Setup = (Join-Path (Split-Path -Parent $PSScriptRoot) 'setup-windows.ps1'))
$ErrorActionPreference = 'Stop'
$work = Join-Path $env:TEMP ("ms-oc2-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
$pass = 0; $fail = 0
function Check($name, $ok, $detail = '') { if ($ok -eq $true) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }
function Try-Value([scriptblock]$b) { try { & $b } catch { "ERROR: $($_.Exception.Message)" } }

# the setup's own functions, taken from the script itself (a name the tested script lacks is simply missing)
$tokens = $null; $errs = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($Setup, [ref]$tokens, [ref]$errs)
$names = 'Have', 'OpenCode-Version', 'OpenCode-AtLeast', 'OpenCode-BinDir', 'OpenCode-ExeVersion', 'Desktop-IsCurrent',
         'Record-Install', 'Record-Leftover', 'Add-UserPath', 'Split-PathList', 'Remove-OldOpenCode', 'OpenCode-First', 'Install-OpenCode'
$defs = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $names -contains $a.Name }, $true))
$assign = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.AssignmentStatementAst] -and $a.Left.Extent.Text -in '$OpenCodeMin', '$OpenCodePin' -and $a.Parent.Parent -is [Management.Automation.Language.ScriptBlockAst] }, $true))
$lib = (@($assign | ForEach-Object { $_.Extent.Text }) + @($defs | ForEach-Object { $_.Extent.Text })) -join "`n"
# for case C only: the real download and signature check (defined after the stand-ins, so they replace them)
$realNames = 'Download', 'Signed-By', 'Not-Signed'
$realLib = (@($ast.FindAll({ param($a) $a -is [Management.Automation.Language.AssignmentStatementAst] -and $a.Left.Extent.Text -eq '$Signers' -and $a.Parent.Parent -is [Management.Automation.Language.ScriptBlockAst] }, $true) | ForEach-Object { $_.Extent.Text }) +
            @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $realNames -contains $a.Name }, $true) | ForEach-Object { $_.Extent.Text })) -join "`n"
# the versions the cases use come from the setup itself ($Pin = installed, $Min = the oldest kept), so a re-pin needs no
# edit here
$src = @($assign | ForEach-Object { $_.Extent.Text }) -join "`n"
$Pin = if ($src -match "\`$OpenCodePin = '([0-9.]+)'") { $Matches[1] } else { '0.0.0' }
$Min = if ($src -match "\`$OpenCodeMin = '([0-9.]+)'") { $Matches[1] } else { '0.0.0' }
$mv = [version]$Min
$Below = if ($mv.Build -gt 0) { "$($mv.Major).$($mv.Minor).$($mv.Build - 1)" } else { "$($mv.Major).$($mv.Minor - 1).99" }
$PinRx = [regex]::Escape($Pin); $MinRx = [regex]::Escape($Min)
"tested: $Setup ($($defs.Count) of $($names.Count) functions found)"

try {
  # ---------- A ----------
  . ([scriptblock]::Create($lib))
  foreach ($c in @(@('1.19.5', '1.19.5'), @('opencode v2.4.2', '2.4.2'), @('2.10.0', '2.10.0'), @('garbage', ''), @('', ''), @('10.0.0.1', ''))) {
    $got = Try-Value { OpenCode-Version $c[0] }
    Check "A version read from '$($c[0])' is '$($c[1])'" ($got -eq $c[1]) "got '$got'"
  }
  Check "A the lowest OpenCode kept is the setup's own ($Min)" ($Min -ne '0.0.0' -and (Try-Value { $OpenCodeMin }) -eq $Min) "got '$(Try-Value { $OpenCodeMin })'"
  Check "A the OpenCode downloaded is the setup's own ($Pin), not below the lowest kept" ($Pin -ne '0.0.0' -and (Try-Value { $OpenCodePin }) -eq $Pin -and [version]$Pin -ge [version]$Min) "got '$(Try-Value { $OpenCodePin })'"
  foreach ($c in @(@('1.19.6', $false), @('1.19.5', $false), @($Below, $false), @($Min, $true), @($Pin, $true), @('2.10.0', $true), @('3.0.0', $true), @('', $false))) {
    $got = Try-Value { OpenCode-AtLeast $c[0] }
    Check "A $($c[0]) counts as at least the minimum: $($c[1])" ($got -eq $c[1]) "got '$got'"
  }
  $env:USERPROFILE0 = $env:USERPROFILE
  $env:USERPROFILE = Join-Path $work 'profileA'
  Check 'A the command line goes to %USERPROFILE%\.opencode\bin' ((Try-Value { OpenCode-BinDir }) -eq (Join-Path $work 'profileA\.opencode\bin')) "got '$(Try-Value { OpenCode-BinDir })'"
  $env:USERPROFILE = $env:USERPROFILE0
  $v2loc = '"C:\Users\x\AppData\Local\Programs\ai.opencode.desktop\Uninstall OpenCode.exe" /currentuser /S'
  $desk = @(
    @('1.19.5', 'OpenCode', '"C:\Users\x\AppData\Local\OpenCode\uninstall.exe" /S', $false),
    @($Min, "OpenCode $Min", $v2loc, $true),
    @($Pin, "OpenCode $Pin", $v2loc, $true),
    @('2.2.6', 'OpenCode 2.2.6', $v2loc, $false),
    @('', 'OpenCode', '"C:\Users\x\AppData\Local\OpenCode\uninstall.exe" /S', $false),
    @('', 'OpenCode', $v2loc, $true))
  foreach ($c in $desk) {
    $e = [pscustomobject]@{ DisplayVersion = $c[0]; DisplayName = $c[1]; QuietUninstallString = $c[2]; UninstallString = ''; InstallLocation = '' }
    $got = Try-Value { Desktop-IsCurrent $e }
    Check "A desktop app '$($c[1])' version '$($c[0])' $(if ($c[3]) { 'is kept' } else { 'is replaced' })" ($got -eq $c[3]) "got '$got'"
  }

  # ---------- B ----------
  # stand-in opencode.exe programs: each prints one fixed line, as the real ones do
  $fakes = @{}
  # vnote: a newer OpenCode that prints a notice before its version line; vbad: one that prints no version (d-1716fb)
  foreach ($v in @(@('v1', '1.19.5'), @('v24', "opencode v$Min"), @('v2', "opencode v$Pin"), @('v210', 'opencode v2.10.0'), @('vnote', 'A new version is available\nopencode v2.9.0'), @('vbad', 'Error: something went wrong'))) {
    $d = Join-Path $work "exe-$($v[0])"; New-Item -ItemType Directory -Force -Path $d | Out-Null
    $exe = Join-Path $d 'opencode.exe'
    Add-Type -OutputType ConsoleApplication -OutputAssembly $exe -TypeDefinition ("public static class P { public static void Main() { System.Console.WriteLine(""" + $v[1] + """); } }")
    $fakes[$v[0]] = $exe
  }
  $zipDir = Join-Path $work 'zip'; New-Item -ItemType Directory -Force -Path $zipDir | Out-Null
  Copy-Item -LiteralPath $fakes['v2'] -Destination (Join-Path $zipDir 'opencode.exe')
  $zip = Join-Path $work 'opencode-windows-x64-baseline.zip'
  Compress-Archive -Path (Join-Path $zipDir 'opencode.exe') -DestinationPath $zip

  function Run-Case($case, [string[]]$userPath, $desktop = '@()', [switch]$NoGui, [string[]]$records = @(), [switch]$Real, [string]$After = '', [int]$InstallerExit = 0) {
    $c = Join-Path $work $case; New-Item -ItemType Directory -Force -Path (Join-Path $c 'profile'), (Join-Path $c 'local'), (Join-Path $c 'state'), (Join-Path $c 'temp') | Out-Null
    $up = ($userPath | ForEach-Object { $_.Replace('<c>', $c) }) -join ';'
    Set-Content -LiteralPath (Join-Path $c 'userpath.txt') -Value $up -Encoding UTF8 -NoNewline
    if ($records.Count) { Set-Content -LiteralPath (Join-Path $c 'state\installed.tsv') -Value ($records | ForEach-Object { $_.Replace('<c>', $c) }) -Encoding UTF8 }
    $s = Join-Path $c 'step.ps1'
    Set-Content -LiteralPath $s -Encoding UTF8 -Value @"
`$ErrorActionPreference = 'Continue'; `$ProgressPreference = 'SilentlyContinue'   # as setup-windows.ps1 sets it: the progress bar slows real downloads in PowerShell 5.1
`$env:USERPROFILE = '$c\profile'; `$env:LOCALAPPDATA = '$c\local'; `$env:TEMP = '$c\temp'
`$env:Path = '$up' + ';' + `$env:SystemRoot + '\System32;' + `$env:SystemRoot + '\System32\WindowsPowerShell\v1.0'
`$StateDir = '$c\state'; `$LogFile = '$c\setup.log'; `$DryRun = `$false; `$NoGui = `$$([bool]$NoGui); `$script:Failed = 0
`$script:Blocked = @(); `$script:RunStart = (Get-Date).AddMinutes(-1)
function Log(`$t) { Add-Content -LiteralPath `$LogFile -Value "`$t" }
function Say(`$t) { Log `$t }
function Step(`$t) { Log "== `$t ==" }
function Ok(`$i, `$d = '') { Log "OK `$i `$d" }
function Warn(`$i, `$d = '') { Log "WARN `$i `$d" }
function Fail(`$i, `$d = '') { Log "FAIL `$i `$d"; `$script:Failed++ }
function Get-UserPathRaw { Get-Content -LiteralPath '$c\userpath.txt' -Raw }
function Set-UserPathRaw([string]`$value) { Set-Content -LiteralPath '$c\userpath.txt' -Value `$value -NoNewline; Log "set user PATH: `$value" }
function Download(`$url, `$dest) { Add-Content -LiteralPath '$c\downloads.txt' -Value `$url; if (`$url -like '*/opencode-windows-x64-baseline.zip') { Copy-Item -LiteralPath '$zip' -Destination `$dest; return `$true }; if (`$url -like '*/opencode-desktop-win-x64.exe') { Set-Content -LiteralPath `$dest -Value 'x'; return `$true }; return `$false }
function Signed-By(`$file, `$name) { `$true }
function Not-Signed(`$name, `$file, `$label = `$name) { Log "NOT SIGNED `$file" }
function Run-Native(`$exe, [string[]]`$argList, `$timeoutSec = 1800) { Add-Content -LiteralPath '$c\runs.txt' -Value ("`$exe " + (`$argList -join ' ')); if (`$exe -like '*opencode-desktop-win-*') { Add-Content -LiteralPath '$c\limits.txt' -Value `$timeoutSec; if ($InstallerExit -eq 124) { New-Item -ItemType Directory -Force (Join-Path `$env:LOCALAPPDATA 'Programs\ai.opencode.desktop') | Out-Null }; $InstallerExit } else { 0 } }
function OpenCode-DesktopEntries { $desktop }
$lib
$(if ($Real) { $realLib })
Install-OpenCode
"resolved=`$((Get-Command opencode -ErrorAction SilentlyContinue | Select-Object -First 1).Source)"
$After
"@
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $s 2>&1 | Out-String
    $r = @{ dir = $c; out = $out }
    $r.log = if (Test-Path (Join-Path $c 'setup.log')) { Get-Content -LiteralPath (Join-Path $c 'setup.log') -Raw } else { '' }
    $r.path = Get-Content -LiteralPath (Join-Path $c 'userpath.txt') -Raw
    $r.rec = @(if (Test-Path (Join-Path $c 'state\installed.tsv')) { @(Get-Content -LiteralPath (Join-Path $c 'state\installed.tsv')) } else { @() })
    $r.dl = @(if (Test-Path (Join-Path $c 'downloads.txt')) { @(Get-Content -LiteralPath (Join-Path $c 'downloads.txt')) } else { @() })
    $r.limits = @(if (Test-Path (Join-Path $c 'limits.txt')) { @(Get-Content -LiteralPath (Join-Path $c 'limits.txt')) } else { @() })
    $r.runs = @(if (Test-Path (Join-Path $c 'runs.txt')) { @(Get-Content -LiteralPath (Join-Path $c 'runs.txt')) } else { @() })
    $r.resolved = if ($out -match 'resolved=(.*)') { $Matches[1].Trim() } else { '' }
    return $r
  }
  # (each list is kept a list: one line read back alone would be a string, and ('x' -match 'y').Count is 1, a false PASS)
  function Plant($case, $rel, $which) { $d = Join-Path (Join-Path $work $case) $rel; New-Item -ItemType Directory -Force -Path $d | Out-Null; Copy-Item -LiteralPath $fakes[$which] -Destination (Join-Path $d 'opencode.exe') }

  # B1: the OpenCode 1.x an older setup installed (its folder and PATH entry recorded) is replaced
  Plant 'b1' 'local\Programs\opencode-cli' 'v1'
  $r = Run-Case 'b1' @('<c>\local\Programs\opencode-cli') -NoGui -records @("core`tdir`t<c>\local\Programs\opencode-cli", "core`tpath`t<c>\local\Programs\opencode-cli")
  $new = Join-Path $r.dir 'profile\.opencode\bin'
  Check 'B1 1.x of an older setup: 2.x installed in .opencode\bin' (Test-Path (Join-Path $new 'opencode.exe')) $r.log
  Check "B1 ... and reported as installed $Pin" ($r.log -match "OK OpenCode command line installed $PinRx") $r.log
  Check 'B1 ... the old copy and its folder are gone' (-not (Test-Path (Join-Path $r.dir 'local\Programs\opencode-cli')))
  Check 'B1 ... the old folder is off the user PATH, the new one on it' ($r.path -notmatch 'opencode-cli' -and $r.path -match [regex]::Escape($new)) $r.path
  Check 'B1 ... typing opencode starts the new one' ($r.resolved -eq (Join-Path $new 'opencode.exe')) "resolved '$($r.resolved)'"
  Check 'B1 ... the uninstall record names the new folder' ($r.rec -contains "core`tdir`t$(Join-Path $r.dir 'profile\.opencode')") ($r.rec -join ' | ')

  # B11 (d-1716fb): an opencode-cli folder the setup's record does not name (the student's own): kept, the new one first
  Plant 'b11' 'local\Programs\opencode-cli' 'v1'
  $r = Run-Case 'b11' @('<c>\local\Programs\opencode-cli') -NoGui
  $new = Join-Path $r.dir 'profile\.opencode\bin'
  Check 'B11 an unrecorded opencode-cli: kept, the new one starts when typing opencode' ((Test-Path (Join-Path $r.dir 'local\Programs\opencode-cli\opencode.exe')) -and $r.resolved -eq (Join-Path $new 'opencode.exe') -and $r.log -match 'kept .*opencode-cli \(not installed by this setup\)') "resolved '$($r.resolved)' / $($r.log)"

  # B2: a newer OpenCode of the student's own (2.10.0, elsewhere on PATH) is kept, nothing downloaded
  Plant 'b2' 'roaming\npm' 'v210'
  $r = Run-Case 'b2' @('<c>\roaming\npm') -NoGui
  Check 'B2 own OpenCode 2.10.0: kept as already installed' ($r.log -match 'OK OpenCode command line version 2\.10\.0 already installed') $r.log
  Check 'B2 ... nothing downloaded' ($r.dl.Count -eq 0) ($r.dl -join ' ')

  # B3: an own OpenCode 1.x earlier on PATH: 2.x installed and put first, the student's copy left alone
  Plant 'b3' 'roaming\npm' 'v1'
  $r = Run-Case 'b3' @('<c>\roaming\npm') -NoGui
  $new = Join-Path $r.dir 'profile\.opencode\bin'
  Check 'B3 own OpenCode 1.x: 2.x installed' ($r.log -match "OK OpenCode command line installed $PinRx") $r.log
  Check 'B3 ... the new folder comes first on the user PATH' (($r.path -split ';')[0] -eq $new) $r.path
  Check 'B3 ... typing opencode starts the new one' ($r.resolved -eq (Join-Path $new 'opencode.exe')) "resolved '$($r.resolved)'"
  Check 'B3 ... the student''s own copy is not deleted' (Test-Path (Join-Path $r.dir 'roaming\npm\opencode.exe'))

  # B4: the same version run twice: the second run finds it in .opencode\bin and downloads nothing
  Plant 'b4' 'profile\.opencode\bin' 'v2'
  $r = Run-Case 'b4' @() -NoGui
  Check "B4 $Pin already in .opencode\bin (not on PATH yet): kept, put on PATH" ($r.log -match "OK OpenCode command line version $PinRx already installed" -and $r.path -match '\.opencode\\bin') "$($r.log) / $($r.path)"
  Check 'B4 ... nothing downloaded' ($r.dl.Count -eq 0) ($r.dl -join ' ')

  # B4b (2026-12-22): older than the one the setup downloads, not older than its minimum: the student's working copy is
  # kept (it updates itself); replacing it failed while OpenCode was running
  Plant 'b4b' 'profile\.opencode\bin' 'v24'
  $r = Run-Case 'b4b' @() -NoGui
  $same = (Get-FileHash (Join-Path $r.dir 'profile\.opencode\bin\opencode.exe')).Hash -eq (Get-FileHash $fakes['v24']).Hash
  Check "B4b $Min already in .opencode\bin: kept, nothing downloaded" ($same -and $r.dl.Count -eq 0 -and $r.log -match "OK OpenCode command line version $MinRx already installed") "$($r.log) / $($r.dl -join ' ')"

  # B9 (d-1716fb): a newer OpenCode in .opencode\bin that prints a notice before its version line: read, kept
  Plant 'b9' 'profile\.opencode\bin' 'vnote'
  $r = Run-Case 'b9' @('<c>\profile\.opencode\bin') -NoGui
  Check 'B9 notice before the version line: 2.9.0 read and kept, nothing downloaded' ($r.log -match 'OK OpenCode command line version 2\.9\.0 already installed' -and $r.dl.Count -eq 0) "$($r.log) / $($r.dl -join ' ')"
  # B10: an OpenCode in .opencode\bin that says no version at all: left as it is (never replaced blindly), a WARN
  Plant 'b10' 'profile\.opencode\bin' 'vbad'
  $r = Run-Case 'b10' @() -NoGui
  $kept = (Get-FileHash (Join-Path $r.dir 'profile\.opencode\bin\opencode.exe')).Hash -eq (Get-FileHash $fakes['vbad']).Hash
  Check 'B10 no version at all: not replaced, a WARN names it' ($kept -and $r.dl.Count -eq 0 -and $r.log -match 'WARN OpenCode command line .*did not say its version') "$($r.log) / $($r.dl -join ' ')"

  # B5-B7: the desktop app (command line already current)
  $v1app = '[pscustomobject]@{ DisplayName = ''OpenCode''; DisplayVersion = ''1.19.5''; QuietUninstallString = ''"C:\old\OpenCode\uninstall.exe" /S''; PSPath = ''Microsoft.PowerShell.Core\Registry::HKEY_CURRENT_USER\x'' }'
  Plant 'b5' 'profile\.opencode\bin' 'v2'
  $r = Run-Case 'b5' @('<c>\profile\.opencode\bin') "@($v1app)" -records @("core`tapp`tOpenCode*")
  Check "B5 desktop app 1.19.5: the $Pin installer is downloaded and run silently" (($r.dl -match "/v$PinRx/opencode-desktop-win-x64\.exe`$").Count -eq 1 -and ($r.runs -match 'opencode-desktop-win-x64\.exe /S$').Count -eq 2) "$($r.dl -join ' ') / $($r.runs -join ' | ')"
  # d-cc698e: the new app first; the old one's uninstaller only after that worked; then the new installer once more,
  # so a Start-menu entry the old uninstaller removed (same name) is put back
  Check 'B5 ... the new app installed first, the 1.x app in its other folder uninstalled after it' ($r.runs.Count -eq 3 -and $r.runs[0] -match 'opencode-desktop-win-x64\.exe /S$' -and $r.runs[1] -eq 'C:\old\OpenCode\uninstall.exe /S' -and $r.runs[2] -match 'opencode-desktop-win-x64\.exe /S$') ($r.runs -join ' | ')
  Check 'B5 ... reported as updated' ($r.log -match "OK OpenCode desktop app updated to $PinRx") $r.log
  foreach ($dv in $Min, $Pin) {
    $case = "b6-$dv"; Plant $case 'profile\.opencode\bin' 'v2'
    $r = Run-Case $case @('<c>\profile\.opencode\bin') "@([pscustomobject]@{ DisplayName = 'OpenCode $dv'; DisplayVersion = '$dv'; QuietUninstallString = '""C:\u\Programs\ai.opencode.desktop\Uninstall OpenCode.exe"" /currentuser /S' })"
    Check "B6 desktop app $($dv): kept, nothing downloaded or run" ($r.dl.Count -eq 0 -and $r.runs.Count -eq 0 -and $r.log -match "OK OpenCode desktop app version $([regex]::Escape($dv)) already installed") "$($r.dl -join ' ') / $($r.runs -join ' | ') / $($r.log)"
  }
  # B8 (d-cc698e): the new installer fails: the old app is left in place (never uninstalled), and the failure is named
  Plant 'b8' 'profile\.opencode\bin' 'v2'
  $r = Run-Case 'b8' @('<c>\profile\.opencode\bin') "@($v1app)" -records @("core`tapp`tOpenCode*") -InstallerExit 1
  Check 'B8 new app installer fails: the 1.x app is not uninstalled' (($r.runs -match 'uninstall\.exe').Count -eq 0 -and $r.log -match 'FAIL OpenCode desktop app installer exit code 1') "$($r.runs -join ' | ') / $($r.log)"
  # B9-B11: the app's installer runs out of time with part of the app in place (VM 2026-11-15 and 2026-12-04: cut off
  # after 10 minutes, 0.34 GB left that the uninstall did not know of)
  Plant 'b9' 'profile\.opencode\bin' 'v2'
  $r = Run-Case 'b9' @('<c>\profile\.opencode\bin') -InstallerExit 124
  $app = Join-Path $r.dir 'local\Programs\ai.opencode.desktop'
  Check 'B9 app installer runs out of time: FAIL named, its folder and Windows entry recorded for the uninstall' ($r.log -match 'FAIL OpenCode desktop app installer exit code 124' -and $r.rec -contains "core`tdir`t$app" -and $r.rec -contains "core`tapp`tOpenCode*") "$($r.rec -join ' | ') / $($r.log)"
  Check 'B9 ... the installer gets 30 minutes, like the other installers (10 ran out on a slow computer)' ($r.limits.Count -ge 1 -and @($r.limits | Where-Object { [int]$_ -lt 1800 }).Count -eq 0) "limits: $($r.limits -join ', ')"
  Plant 'b10' 'profile\.opencode\bin' 'v2'
  New-Item -ItemType Directory -Force (Join-Path $work 'b10\local\Programs\ai.opencode.desktop') | Out-Null
  $r = Run-Case 'b10' @('<c>\profile\.opencode\bin') -InstallerExit 124
  Check 'B10 the same, the app folder was there before: nothing recorded' ($r.log -match 'FAIL OpenCode desktop app installer exit code 124' -and @($r.rec | Where-Object { $_ -match 'ai\.opencode\.desktop|OpenCode\*' }).Count -eq 0) "$($r.rec -join ' | ')"
  Plant 'b11' 'profile\.opencode\bin' 'v2'
  $r = Run-Case 'b11' @('<c>\profile\.opencode\bin') "@($v1app)" -InstallerExit 124
  $app = Join-Path $r.dir 'local\Programs\ai.opencode.desktop'
  Check 'B11 the same over the student''s own 1.x app: the new folder recorded, the Windows entry (theirs too) not' ($r.rec -contains "core`tdir`t$app" -and $r.rec -notcontains "core`tapp`tOpenCode*") "$($r.rec -join ' | ')"
  Plant 'b12' 'profile\.opencode\bin' 'v2'
  $r = Run-Case 'b12' @('<c>\profile\.opencode\bin') -InstallerExit 1
  Check 'B12 control: the installer fails with no folder left: no folder recorded' (@($r.rec | Where-Object { $_ -match 'ai\.opencode\.desktop' }).Count -eq 0 -and $r.log -match 'FAIL OpenCode desktop app installer exit code 1') "$($r.rec -join ' | ')"
  # B7: a student's own older app (not in the record): updated, but not recorded as the setup's
  Plant 'b7' 'profile\.opencode\bin' 'v2'
  $r = Run-Case 'b7' @('<c>\profile\.opencode\bin') "@($v1app)"
  Check 'B7 the student''s own 1.x app: updated, not recorded as the setup''s' (($r.runs -match '/S$').Count -eq 3 -and ($r.rec -notcontains "core`tapp`tOpenCode*")) "$($r.runs -join ' | ') / $($r.rec -join ' | ')"

  # ---------- C (MS_TEST_REAL_OPENCODE=1): the real thing in a scratch profile ----------
  # The real OpenCode 1.19.6 where older setups put it, then the setup's real download from GitHub, its real signature
  # check, and the installed OpenCode really answering on a free model (its settings and chats stay in the scratch profile).
  $v1real = Join-Path (Split-Path -Parent $PSScriptRoot) 'tmp\oc-v1\bin\opencode.exe'
  if ($env:MS_TEST_REAL_OPENCODE -ne '1') { 'SKIP C real download and free model (set MS_TEST_REAL_OPENCODE=1)' }
  elseif (-not (Test-Path -LiteralPath $v1real)) { Check 'C a real OpenCode 1.19.6 is in tmp\oc-v1\bin' $false $v1real }
  else {
    $d = Join-Path $work 'c1\local\Programs\opencode-cli'; New-Item -ItemType Directory -Force -Path $d | Out-Null
    Copy-Item -LiteralPath $v1real -Destination (Join-Path $d 'opencode.exe')
    $afterScript = @'
$w = Join-Path $env:USERPROFILE 'course'; New-Item -ItemType Directory -Force $w | Out-Null; Set-Location $w
"version=$(& opencode --version 2>&1 | Select-Object -First 1)"
foreach ($m in 'opencode/deepseek-v4.1-flash-free', 'opencode/mimo-v2.6-flash-free') {
  $o = (& opencode run --standalone -m $m 'Reply with exactly the word PONG' 2>&1 | Out-String)
  if ($o -match '(?m)^\s*PONG\s*$') { "answered=$m"; break } else { "noanswer=$m $(($o -split "`n" | Select-Object -Last 2) -join ' ')" }
}
"leftover=$(@(Get-CimInstance Win32_Process -Filter "Name='opencode.exe'" | Where-Object { $_.ExecutablePath -like "$env:USERPROFILE*" }).Count)"
'@
    $r = Run-Case 'c1' @('<c>\local\Programs\opencode-cli') -NoGui -Real -After $afterScript -records @("core`tdir`t<c>\local\Programs\opencode-cli", "core`tpath`t<c>\local\Programs\opencode-cli")
    $new = Join-Path $r.dir 'profile\.opencode\bin\opencode.exe'
    Check 'C real: the download from GitHub passed the signature check (Anomaly Innovations)' ($r.log -match "signed by 'Anomaly Innovations, Inc https://anoma.ly/'" -and $r.log -notmatch 'NOT SIGNED|is not signed') $r.log
    Check "C real: OpenCode $Pin installed in .opencode\bin, the real 1.19.6 removed" ((Test-Path $new) -and -not (Test-Path (Join-Path $d 'opencode.exe')) -and $r.log -match "OK OpenCode command line installed $PinRx") $r.log
    Check 'C real: typing opencode starts OpenCode 2' ($r.resolved -eq $new -and $r.out -match 'version=opencode v2\.') "$($r.resolved) / $($r.out)"
    Check 'C real: a free model answers through the installed OpenCode' ($r.out -match 'answered=opencode/') $r.out
    Check 'C real: no OpenCode process left running' ($r.out -match 'leftover=0') $r.out
  }
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  if ($env:USERPROFILE0) { $env:USERPROFILE = $env:USERPROFILE0; Remove-Item Env:\USERPROFILE0 }
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"RESULT pass=$pass fail=$fail"
exit $fail
