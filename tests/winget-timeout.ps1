# A winget try that runs out of time may still have installed the program (VM 2026-12-04: Git's per-account run was cut
# off after 60 min with Git in place; the next run said "already installed", so Git was not recorded as this setup's and
# the uninstall would have left it). Tests Winget-Install with a stand-in Run-Native, and the install loop's own
# handling, on the real setup-windows.ps1 functions; nothing is installed.
#   powershell -ExecutionPolicy Bypass -File tests\winget-timeout.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$setup = Join-Path $root 'setup-windows.ps1'
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }
$tokens = $null; $errs = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($setup, [ref]$tokens, [ref]$errs)
Check 'setup-windows.ps1 parses' ($errs.Count -eq 0) ($errs | Out-String)
$def = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in 'Winget-Install', 'Arp-Grew' }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
$work = Join-Path $env:TEMP ("ms-wgt-{0}" -f [guid]::NewGuid()); New-Item -ItemType Directory -Force $work | Out-Null
try {
  # Run-Native returns the given codes one after another (one per winget run)
  function Case($codes, $id = 'Git.Git') {
    Set-Content -LiteralPath "$work\codes.txt" -Value ($codes -join "`n")
    $stub = @"
function Run-Native(`$e, `$a, `$t) { `$c = @(Get-Content -LiteralPath '$work\codes.txt'); Set-Content -LiteralPath '$work\codes.txt' -Value (`$c | Select-Object -Skip 1); Add-Content -LiteralPath '$work\calls.txt' -Value (`$a -join ' '); if ([int]`$c[0] -eq 124) { Add-Content -LiteralPath '$work\arp.txt' -Value 'New.Program' }; [int]`$c[0] }
function Arp-Names { @(Get-Content -LiteralPath '$work\arp.txt') }   # a timed-out run added a program to Windows' list (tests\unrecorded.ps1 checks the case where it did not)
function Refresh-Path {}; function Log(`$m) { Add-Content -LiteralPath '$work\log.txt' -Value `$m }; function Start-Sleep {}
"@
    Remove-Item -LiteralPath "$work\calls.txt" -ErrorAction SilentlyContinue; Set-Content -LiteralPath "$work\arp.txt" -Value 'Old.Program'
    & ([scriptblock]::Create("$def`n$stub`n`$r = Winget-Install '$id'; @(`$r, `$script:WingetFresh, `$script:WingetTimedOut)"))
  }
  $already = -1978335135; $noUpgrade = -1978335189

  # 1. per-account run times out, the all-users run then says "already installed": this setup installed it
  $r = Case @(124, $already)
  Check 'timed out, then "already installed": counted as installed by this setup' ($r[0] -eq $true -and $r[1] -eq $true) "got $($r -join ',')"
  $r = Case @(124, $noUpgrade)
  Check 'timed out, then "no applicable upgrade": counted as installed by this setup' ($r[0] -eq $true -and $r[1] -eq $true) "got $($r -join ',')"
  # 2. control: "already installed" with no timeout before it stays NOT this setup's (the program was here before)
  $r = Case @(-1978335216, $already)
  Check 'failed (not timed out), then "already installed": not counted as this setup''s' ($r[0] -eq $true -and $r[1] -eq $false) "got $($r -join ',')"
  $r = Case @($already)
  Check '"already installed" at once: not counted as this setup''s' ($r[0] -eq $true -and $r[1] -eq $false) "got $($r -join ',')"
  # 3. a clean install is fresh, and leaves no timeout behind
  $r = Case @(0)
  Check 'installed at once: fresh, no timeout' ($r[0] -eq $true -and $r[1] -eq $true -and $r[2] -eq $false) "got $($r -join ',')"
  # 4. one-scope ids (uv, Quarto, VS Code, Node.js): the only run times out -> false, but the timeout is remembered so
  #    the install loop can look for the program before downloading a second copy
  foreach ($id in 'astral-sh.uv', 'Posit.Quarto', 'Microsoft.VisualStudioCode', 'OpenJS.NodeJS.LTS') {
    $r = Case @(124) $id
    Check "$id timed out: winget failed, the timeout remembered" ($r[0] -eq $false -and $r[2] -eq $true) "got $($r -join ',')"
  }
  # 5. a later winget call starts clean (the flag is per call, not left over from the tool before)
  $null = Case @(124, $already)
  $r = Case @(0) 'OpenJS.NodeJS.LTS'
  Check 'the timeout flag is reset for the next program' ($r[2] -eq $false) "got $($r -join ',')"

  # 6. the install loop: after a failed winget whose try timed out, a program that is now here is recorded as this
  #    setup's, before any second route (direct download) runs
  $loop = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.IfStatementAst] -and $a.Extent.Text -match '^if \(\$wingetOk\) \{ \$found = Find-Tool \$t \}' }, $true))
  Check 'install loop: one "if winget ok" statement found' ($loop.Count -eq 1) "found $($loop.Count)"
  if ($loop.Count -eq 1) {
    $clauses = $loop[0].Clauses
    Check 'install loop: a timed-out winget whose program is here counts as installed' ($clauses.Count -eq 2 -and $clauses[1].Item1.Extent.Text -match 'WingetTimedOut' -and $clauses[1].Item2.Extent.Text -match '\$wingetOk = \$true' -and $clauses[1].Item2.Extent.Text -match 'WingetFresh = (\$true|\[bool\]\(Arp-Grew\))') ($loop[0].Extent.Text)
    # run that very statement with stand-ins: timed out, program present -> ok and fresh
    $stmt = $loop[0].Extent.Text
    $r = & ([scriptblock]::Create("function Find-Tool(`$t) { 'C:\x\git.exe' }; function Log {}; function Arp-Grew { `$true }; `$t = @{ id = 'Git.Git'; name = 'Git' }; `$wingetOk = `$false; `$script:WingetTimedOut = `$true; `$script:WingetFresh = `$false`n$stmt`n@(`$wingetOk, `$script:WingetFresh, `$found)"))
    Check 'install loop (run): timed out + program here -> installed, fresh' ($r[0] -eq $true -and $r[1] -eq $true -and $r[2] -eq 'C:\x\git.exe') "got $($r -join ',')"
    $r = & ([scriptblock]::Create("function Find-Tool(`$t) { 'C:\x\git.exe' }; function Log {}; function Arp-Grew { `$true }; `$t = @{ id = 'Git.Git'; name = 'Git' }; `$wingetOk = `$false; `$script:WingetTimedOut = `$false; `$script:WingetFresh = `$false; `$found = `$null`n$stmt`n@(`$wingetOk, `$script:WingetFresh)"))
    Check 'install loop (run, control): no timeout -> still failed, not fresh' ($r[0] -eq $false -and $r[1] -eq $false) "got $($r -join ',')"
    $r = & ([scriptblock]::Create("function Find-Tool(`$t) { `$null }; function Log {}; function Arp-Grew { `$true }; `$t = @{ id = 'Git.Git'; name = 'Git' }; `$wingetOk = `$false; `$script:WingetTimedOut = `$true; `$script:WingetFresh = `$false; `$found = `$null`n$stmt`n@(`$wingetOk, `$script:WingetFresh)"))
    Check 'install loop (run): timed out, program absent -> failed (second route next)' ($r[0] -eq $false -and $r[1] -eq $false) "got $($r -join ',')"
  }
  # 7. winget says "installed" but the program is missing: every tool that has a second route (a direct download) must
  #    reach it, never the "winget reported success" FAIL (VM 2026-12-04: Node.js, whose route came 2026-12-03, and R
  #    were missing from the hand-kept list, so the student got a FAIL and no Node.js)
  $txt = Get-Content -LiteralPath $setup -Raw
  $routes = @([regex]::Matches($txt, "elseif \(\`$t\.name -eq '([^']+)' -and \(") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
  $m = [regex]::Match($txt, "elseif \(\`$wingetOk -and \`$t\.name -notin ([^)]+)\) \{ Fail")
  $listed = @([regex]::Matches($m.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
  Check 'second routes found (at least uv, Node.js, Git, R, RStudio, Quarto, VS Code)' ($routes.Count -ge 7) ($routes -join ', ')
  foreach ($r in $routes) { Check "winget ""success"" without the program: $r goes on to its second route" ($listed -contains $r) "list: $($listed -join ', ')" }
  # 8. every per-tool winget flag starts clean before each tool's winget step, also when that step is skipped (GitHub
  #    blocked): a flag left from the tool before read as this tool's (cross-model review 2026-12-05: WingetTimedOut
  #    carried over; WingetCancelled was never reset, so one "No" made every later tool fail as "permission refused").
  #    Checked on the loop's text (the statement right before the winget call), and every flag Winget-Install sets is named.
  $setFlags = @([regex]::Matches($def, '\$script:(Winget\w+) = \$true') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
  $mr = [regex]::Match($txt, '(?m)^(.*)\r?\n\s*\$wingetOk = .*\(Winget-Install \$t\.id\)')
  Check 'install loop: the line before the winget call found' $mr.Success
  foreach ($fl in @($setFlags + 'WingetFresh' | Sort-Object -Unique)) {
    Check "install loop: `$script:$fl is reset before each tool's winget step" ($mr.Groups[1].Value -match "\`$script:$fl = \`$false") $mr.Groups[1].Value
  }
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
"RESULT pass=$pass fail=$fail"
exit $fail
