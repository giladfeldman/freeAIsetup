# The remaining "an install left something the setup did not record" cases (d-026edc, cross-model review 2026-12-05),
# each run on the real setup-windows.ps1 functions with stand-ins; nothing is installed:
#  a. a folder a failed winget try made is the setup's, so the direct route's failure records it
#  b. winget said "installed" but the program is not where the setup looks: the winget id is recorded all the same
#  c. a program that runs out of time is stopped with every program it started
#  d. a VS Code add-on whose install ran out of time, and uv files a failed copy left, are recorded
#  e. timed out, then "already installed": the setup's only when Windows' list of programs grew meanwhile
#   powershell -ExecutionPolicy Bypass -File tests\unrecorded.ps1 [-Root <folder with setup-windows.ps1>]
param([string]$Root = '')
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }
$work = Join-Path $env:TEMP ("ms-unrec-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }
$keepLocal = $env:LOCALAPPDATA; $keepProfile = $env:USERPROFILE
try {
  $src = Join-Path $Root 'setup-windows.ps1'
  $ast = [Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
  $fns = @{}; foreach ($f in $ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $fns[$f.Name] = $f.Extent.Text }
  function Lift([string[]]$names) { ($names | ForEach-Object { $fns[$_] }) -join "`n" }
  foreach ($n in 'Was-There', 'Direct-Dirs', 'Arp-Names', 'Arp-Grew', 'Stop-Tree') { Check "the setup defines $n" ([bool]$fns[$n]) }
  New-Item -ItemType Directory -Force -Path $work | Out-Null
  $st = Join-Path $work 'state'
  $common = "function Log(`$m) { Add-Content -LiteralPath '$work\log.txt' -Value `$m }; function Say(`$m) {}; function Ok(`$a, `$b = '') {}; function Warn(`$a, `$b = '') {}; function Fail(`$a, `$b = '') {}
`$StateDir = '$st'; `$DryRun = `$false"
  function Rec { if (Test-Path -LiteralPath "$st\installed.tsv") { @(Get-Content -LiteralPath "$st\installed.tsv" -Encoding UTF8) } else { @() } }
  function Reset { Remove-Item -LiteralPath $st -Recurse -Force -ErrorAction SilentlyContinue }

  # a. Direct-Dirs, and Was-There with the folders seen before the winget try
  $env:LOCALAPPDATA = Join-Path $work 'local'
  New-Item -ItemType Directory -Force -Path "$work\local\Programs\Quarto", "$work\local\Programs\R\R-4.6.2" | Out-Null
  if ($fns['Direct-Dirs'] -and $fns['Was-There']) {
    $seen = & ([scriptblock]::Create("$(Lift 'Direct-Dirs')`n@(Direct-Dirs)"))
    Check 'a. Direct-Dirs lists the direct-route folders that are here' ($seen.Count -eq 2 -and $seen -contains "$work\local\Programs\Quarto" -and $seen -contains "$work\local\Programs\R\R-4.6.2") ($seen -join ' | ')
    $wt = [scriptblock]::Create("$(Lift 'Was-There')`n$common`n`$script:RunMode = 'first'; `$script:SeenBefore = `$args[0]; Was-There `$args[1] 'bin\quarto.exe'")
    New-Item -ItemType Directory -Force -Path "$work\local\Programs\RStudio" | Out-Null   # made "by winget" after the list was taken
    Check 'a. first run: a folder there before the winget try stays the student''s' (& $wt $seen "$work\local\Programs\Quarto")
    Check 'a. first run: a folder the winget try made is the setup''s' (-not (& $wt $seen "$work\local\Programs\RStudio"))
    Check 'a. outside a winget try (no list), the first-run rule holds' (& $wt $null "$work\local\Programs\RStudio")
  }
  $text = Get-Content -Raw -LiteralPath $src
  Check 'a. the install loop takes the list just before each winget try' ($text -match '(?s)\$script:SeenBefore = @\(Direct-Dirs\)[^\n]*\n[^\n]*\n\s*\$wingetOk = ')

  # e. Winget-Install: timed out, then "already installed" -> fresh only when Windows' list grew
  $already = -1978335135
  function Wg($codes, $arpAfter) {
    Set-Content -LiteralPath "$work\codes.txt" -Value ($codes -join "`n")
    Set-Content -LiteralPath "$work\arp.txt" -Value 'Old.Program'
    $stub = "function Run-Native(`$e, `$a, `$t) { `$c = @(Get-Content -LiteralPath '$work\codes.txt'); Set-Content -LiteralPath '$work\codes.txt' -Value (`$c | Select-Object -Skip 1); if ([int]`$c[0] -eq 124) { Set-Content -LiteralPath '$work\arp.txt' -Value $(if ($arpAfter) { "@('Old.Program', '$arpAfter')" } else { "'Old.Program'" }) }; [int]`$c[0] }
function Arp-Names { @(Get-Content -LiteralPath '$work\arp.txt') }; function Refresh-Path {}; function Start-Sleep {}"
    & ([scriptblock]::Create("$(Lift 'Winget-Install', 'Arp-Grew')`n$common`n$stub`n`$r = Winget-Install 'Git.Git'; @(`$r, `$script:WingetFresh)"))
  }
  $r = Wg @(124, $already) 'Git_is1'
  Check 'e. timed out, then "already installed", Windows lists a new program: the setup''s' ($r[0] -eq $true -and $r[1] -eq $true) "got $($r -join ',')"
  $r = Wg @(124, $already) $null
  Check 'e. timed out, then "already installed", Windows lists nothing new: the student''s' ($r[0] -eq $true -and $r[1] -eq $false) "got $($r -join ',')"
  $r = Wg @(0) $null
  Check 'e. installed at once: the setup''s (control)' ($r[0] -eq $true -and $r[1] -eq $true) "got $($r -join ',')"

  # b. and e. in the install loop: the statements that follow the winget try, run with stand-ins
  $loopIf = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.IfStatementAst] -and $a.Extent.Text -match '^if \(\$wingetOk\) \{ \$found = Find-Tool \$t \}' }, $true))
  $bIf = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.IfStatementAst] -and $a.Extent.Text -match '^if \(\$wingetOk -and -not \$found -and \$script:WingetFresh\)' }, $true))
  Check 'b. the install loop has the "winget said installed, program not found" record' ($bIf.Count -eq 1) "found $($bIf.Count)"
  function LoopRun($wingetOk, $timedOut, $foundAfter, $arpGrew) {
    Reset
    $body = "$common
function Record-Install(`$part, `$kind, `$target) { New-Item -ItemType Directory -Force -Path '$st' | Out-Null; Add-Content -LiteralPath '$st\installed.tsv' -Value ""`$part``t`$kind``t`$target"" }
function Find-Tool(`$t) { $(if ($foundAfter) { "'C:\x'" } else { '$null' }) }; function Arp-Grew { `$$arpGrew }
`$t = @{ part = 'node'; id = 'OpenJS.NodeJS.LTS'; name = 'Node.js' }; `$found = `$null
`$wingetOk = `$$wingetOk; `$script:WingetTimedOut = `$$timedOut; `$script:WingetFresh = `$$wingetOk
$(if ($loopIf.Count) { $loopIf[0].Extent.Text })
$(if ($bIf.Count) { $bIf[0].Extent.Text })
@(`$wingetOk, `$script:WingetFresh)"
    & ([scriptblock]::Create($body))
  }
  $r = LoopRun $true $false $false $false
  Check 'b. winget said installed, program not found: its id is recorded' ((Rec) -contains "node`twinget`tOpenJS.NodeJS.LTS") ((Rec) -join ' | ')
  $r = LoopRun $true $false $true $false
  Check 'b. winget installed and the program is found: nothing recorded here (the loop records it later; control)' ((Rec).Count -eq 0) ((Rec) -join ' | ')
  $r = LoopRun $false $true $true $false
  Check 'e. loop: timed out, program now here, Windows lists nothing new: not the setup''s' ($r[0] -eq $true -and $r[1] -eq $false) "got $($r -join ',')"
  $r = LoopRun $false $true $true $true
  Check 'e. loop: timed out, program now here, Windows lists a new program: the setup''s' ($r[0] -eq $true -and $r[1] -eq $true) "got $($r -join ',')"

  # c. Run-Native stops a timed-out program together with the programs it started
  $pidFile = Join-Path $work 'child.pid'
  $parent = Join-Path $work 'parent.ps1'
  Set-Content -LiteralPath $parent -Value "`$c = Start-Process -FilePath powershell.exe -ArgumentList '-NoProfile','-Command','Start-Sleep 120' -NoNewWindow -PassThru; Set-Content -LiteralPath '$pidFile' -Value `$c.Id; Start-Sleep 120"
  $env:TEMP2 = $env:TEMP
  $code = & ([scriptblock]::Create("$(Lift 'Run-Native', 'Stop-Tree')`n$common`nRun-Native 'powershell.exe' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', '$parent') 6"))
  Start-Sleep -Milliseconds 1500
  $childId = if (Test-Path -LiteralPath $pidFile) { [int](Get-Content -LiteralPath $pidFile) } else { 0 }
  $alive = if ($childId) { [bool](Get-Process -Id $childId -ErrorAction SilentlyContinue) } else { $null }
  Check 'c. the timed-out run returns 124 (control)' ($code -eq 124) "got $code"
  Check 'c. the program it started is stopped too' ($childId -and -not $alive) "child $childId alive=$alive"
  if ($childId -and $alive) { Stop-Process -Id $childId -Force -ErrorAction SilentlyContinue }

  # d. a VS Code add-on that ran out of time is recorded; one that failed outright is not
  function Ext($rc) {
    Reset
    $stub = "function Find-Tool(`$t) { 'C:\code' }; function Tool-Def(`$n) { @{} }; function Code-Wanted { @('pub.addon') }; `$CodeNames = @{ 'pub.addon' = 'Addon' }
`$CodeMinVersions = @{ 'pub.addon' = '1.0.0' }; function Code-Cli(`$d) { 'code' }; function Code-Extensions(`$c) { @{} }; function Recorded-Exts { @() }
function Code-Iso { @() }; function Older-Than(`$a, `$b) { `$false }; function Run-Native(`$e, `$a, `$t) { $rc }"
    & ([scriptblock]::Create("$(Lift 'Install-CodeExtensions', 'Record-Install')`n$common`n$stub`nInstall-CodeExtensions"))
  }
  Ext 124
  Check 'd. a VS Code add-on whose install ran out of time is recorded' ((Rec) -contains "vscode`tvsext`tpub.addon") ((Rec) -join ' | ')
  Ext 1
  Check 'd. a VS Code add-on whose install failed outright is not (control)' ((Rec).Count -eq 0) ((Rec) -join ' | ')

  # d. uv's direct copy that left some files: the ones this run put there are recorded, one the student had is not
  Reset
  $env:USERPROFILE = Join-Path $work 'home'; $bin = "$env:USERPROFILE\.local\bin"
  New-Item -ItemType Directory -Force -Path $bin | Out-Null; Set-Content -LiteralPath "$bin\uvx.exe" -Value 'theirs'
  $stub = "function Download(`$u, `$d) { Set-Content -LiteralPath `$d -Value 'x'; `$true }; function Signed-By(`$f, `$n) { `$true }; function Not-Signed(`$a, `$b) {}; function Refresh-Path {}
function Expand-Archive { param(`$LiteralPath, `$DestinationPath, [switch]`$Force) foreach (`$e in 'uvw.exe', 'uvx.exe') { Set-Content -LiteralPath (Join-Path `$DestinationPath `$e) -Value 'x' } }
`$script:Blocked = @()"
  $ok = & ([scriptblock]::Create("$(Lift 'Install-UvDirect', 'Record-Install', 'Record-Leftover')`n$common`n$stub`nInstall-UvDirect"))
  Check 'd. uv: the copy without uv.exe fails (control)' ($ok -eq $false) "got $ok"
  Check 'd. uv: a file this run copied is recorded' ((Rec) -contains "core`tfile`t$bin\uvw.exe") ((Rec) -join ' | ')
  Check 'd. uv: a file the student had is not recorded' (-not ((Rec) -match 'uvx\.exe')) ((Rec) -join ' | ')
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  $env:LOCALAPPDATA = $keepLocal; $env:USERPROFILE = $keepProfile
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"RESULT pass=$pass fail=$fail"
