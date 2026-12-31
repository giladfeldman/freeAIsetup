# What the Windows setup makes outside any installer's files is recorded, and the uninstall removes it (d-abbcf5: the
# AI keys in %USERPROFILE%\.config\metascience, the AI switch's state in .local\state\metascience, matplotlib's
# .matplotlib, uv's %APPDATA%\uv and %LOCALAPPDATA%\uv); uv's own clean-up during the uninstall makes no folder that
# then stays (d-f6cc3d). Offline: the profile folders are scratch folders, other programs' removers are only named.
#   powershell -ExecutionPolicy Bypass -File tests\side-records.ps1 [-Root <folder with setup-windows.ps1>]
param([string]$Root = '')
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }
$work = Join-Path $env:TEMP ("ms-side-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }
$keep = @{ USERPROFILE = $env:USERPROFILE; APPDATA = $env:APPDATA; LOCALAPPDATA = $env:LOCALAPPDATA }
try {
  $src = Join-Path $Root 'setup-windows.ps1'
  $ast = [Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
  $defs = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in 'Record-Install', 'Side-Dirs', 'Record-Side' }, $true) |
           ForEach-Object { $_.Extent.Text }) -join "`n"
  $text = Get-Content -Raw -LiteralPath $src
  Check 'the setup defines Side-Dirs and Record-Side' ($defs -match 'function Side-Dirs' -and $defs -match 'function Record-Side')
  Check 'the full run records side folders before the installs and after the check' (
    $text -match "(?s)Record-Side 'before'.{0,200}Install-Tools" -and $text -match "(?s)Run-Check\s*\r?\n\s*Record-Side 'after'")

  # the setup side
  $p = Join-Path $work 'profile'; $env:USERPROFILE = $p; $env:APPDATA = "$p\AppData\Roaming"; $env:LOCALAPPDATA = "$p\AppData\Local"
  New-Item -ItemType Directory -Force -Path "$p\AppData\Local\uv" | Out-Null   # uv's local folder was there before the setup
  $state = Join-Path $work 'state'
  if ($defs -match 'function Side-Dirs') {
    & ([scriptblock]::Create("$defs`nfunction Log(`$m) {}`nfunction Warn(`$a, `$b) {}`n`$StateDir = '$state'; `$DryRun = `$false
      `$script:SideBefore = @(Side-Dirs | Where-Object { Test-Path -LiteralPath `$_ })
      Record-Side 'before'
      foreach (`$d in '.matplotlib', '.config\metascience\keys', 'AppData\Roaming\uv\python') { New-Item -ItemType Directory -Force -Path (Join-Path '$p' `$d) | Out-Null }
      Record-Side 'after'"))
  }
  $r = if (Test-Path -LiteralPath "$state\installed.tsv") { @(Get-Content -LiteralPath "$state\installed.tsv" -Encoding UTF8) } else { @() }
  Check "the setup's keys folder is recorded" ($r -contains "core`tdir`t$p\.config\metascience") ($r -join ' | ')
  Check "the AI switch's state folder is recorded before it exists" ($r -contains "core`tdir`t$p\.local\state\metascience") ($r -join ' | ')
  Check "matplotlib's folder, made by this run, is recorded" ($r -contains "core`tdir`t$p\.matplotlib") ($r -join ' | ')
  Check "uv's roaming folder, made by this run, is recorded" ($r -contains "core`tdir`t$p\AppData\Roaming\uv") ($r -join ' | ')
  Check "uv's local folder, there before, is not recorded" (-not ($r -match 'AppData\\Local\\uv')) ($r -join ' | ')
  Check 'each folder is recorded once' ($r.Count -eq @($r | Select-Object -Unique).Count) ($r -join ' | ')

  # the uninstall side (d-f6cc3d): uv's clean-up runs with no uv folder at all; the folder it makes goes again, and a uv
  # folder the student already had stays
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  New-Item -ItemType Directory -Force -Path "$p\AppData\Local\uv\cache", "$state" | Out-Null   # the student's own, before
  Set-Content -LiteralPath "$p\AppData\Local\uv\cache\mine.txt" -Value 'x'
  Set-Content -LiteralPath "$state\installed.tsv" -Value "core`tuvdata`tPython and downloads kept by uv" -Encoding UTF8
  Set-Content -LiteralPath "$state\parts.txt" -Value 'python' -Encoding ASCII
  $env:MS_STATE_DIR = $state; $env:MS_TEST_FAKE_UNINSTALL = '1'; $env:MS_TEST_UV_MAKES_DIRS = '1'
  $out = Join-Path $work 'out.txt'; $in = Join-Path $work 'in.txt'; Set-Content -LiteralPath $in -Value '' -Encoding ASCII
  $pr = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Root 'lib\uninstall-windows.ps1')`"", '-Parts', 'all', '-Yes') `
        -RedirectStandardInput $in -RedirectStandardOutput $out -RedirectStandardError "$out.err" -PassThru -WindowStyle Hidden
  $null = $pr.Handle; $pr.WaitForExit()
  $o = Get-Content -Raw -LiteralPath $out
  Check 'the uninstall ran uv''s clean-up (control)' ($o -match 'Python and downloads kept by uv') $o
  $l = [regex]::Match($o, 'log: (\S+\.log)').Groups[1].Value; $log = if ($l -and (Test-Path -LiteralPath $l)) { Get-Content -Raw -LiteralPath $l } else { '' }
  Check 'a uv folder made by the clean-up itself is removed' (-not (Test-Path -LiteralPath "$p\AppData\Roaming\uv") -and $log -match 'uv made it during the uninstall') "$o $log"
  Check 'a uv folder the student already had stays' (Test-Path -LiteralPath "$p\AppData\Local\uv\cache\mine.txt") $o
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  foreach ($k in $keep.Keys) { Set-Item -Path "Env:\$k" -Value $keep[$k] }
  foreach ($v in 'MS_STATE_DIR', 'MS_TEST_FAKE_UNINSTALL', 'MS_TEST_UV_MAKES_DIRS') { Remove-Item "Env:\$v" -ErrorAction SilentlyContinue }
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"RESULT pass=$pass fail=$fail"
