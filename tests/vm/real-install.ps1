# Host side: a real install on a fresh Windows VM, then the install record and the uninstall (d-859431), and the
# disk space of each part (d-d30643). Results in tests\vm\results\<Tag>\ (host.txt, measure-*.txt, uninstall-*.txt).
#   $env:MSVM_ACCOUNTS = "<path to vm-test-accounts.txt>"; powershell -ExecutionPolicy Bypass -File tests\vm\real-install.ps1
# Needs dist\metascience-setup.zip (python make_zip.py) copied to tests\vm\metascience-setup.zip.
param([string]$Tag = 'RI1', [int]$MaxMin = 240, [switch]$Running,   # -Running: use the VM as it runs now (already restored and signed in)
  [string]$SetupArgs = '-Yes',    # e.g. '-Yes -Components vscode': one part per run gives that part's size and fits in an hour
  [string]$UnParts = 'all',       # what the uninstall removes (-Parts)
  [switch]$UninstallOnly,         # the install is already on the VM's disk (an earlier, cut-off run): only measure and uninstall
  [string]$UserPrep = '',          # PowerShell run as the student before the setup (run-case -UserPrep), e.g. a broken winget
  [string]$BeforeUninstall = '')   # PowerShell run as the student before the uninstall, e.g. undo the UserPrep
. "$PSScriptRoot\vmlib.ps1"
$res = Join-Path $Results $Tag
function Note($t) { $line = (Get-Date -Format HH:mm:ss) + " [$Tag] $t"; Write-Output $line; Add-Content -LiteralPath (Join-Path $res 'host.txt') -Value $line }

# What is on disk, as the student: free space, the install record, and the size of each part's folders.
$measure = @'
function Gb($path) { if (Test-Path -LiteralPath $path) { [math]::Round(((Get-ChildItem -LiteralPath $path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum) / 1GB, 2) } else { 'absent' } }
$L = $env:LOCALAPPDATA; $P = $env:ProgramFiles; $U = $env:USERPROFILE
'free C: GB ' + [math]::Round((Get-PSDrive C).Free / 1GB, 2)
'--- installed.tsv'
Get-Content -LiteralPath "$L\MetaScience\installed.tsv" -Encoding UTF8 -ErrorAction SilentlyContinue
'--- each recorded path exists?'
# PowerShell names ignore case: a loop variable named l or p would overwrite L or P (it did: RI1, 2026-11-15)
foreach ($rec in @(Get-Content -LiteralPath "$L\MetaScience\installed.tsv" -Encoding UTF8 -ErrorAction SilentlyContinue)) {
  $f = $rec -split "`t"; if ($f[1] -in 'dir', 'file', 'inno') { "{0,-6} {1}  {2}" -f $(if (Test-Path -LiteralPath $f[2]) { 'yes' } else { 'NO' }), $f[1], $f[2] } }
'--- sizes (GB)'
foreach ($dir in "$L\Programs\R", "$P\R", "$L\Programs\RStudio", "$P\RStudio", "$L\Programs\Quarto", "$P\Quarto", "$L\Programs\nodejs", "$P\nodejs",
  "$L\Microsoft\WinGet\Packages", "$L\Programs\MinGit", "$P\Git", "$L\Programs\Git", "$U\.local\bin", "$L\uv", "$U\MetaScience\.venv",
  "$L\Programs\Microsoft VS Code", "$U\.vscode", "$env:APPDATA\Code", "$L\Programs\opencode-cli", "$L\Programs\OpenCode", "$L\Programs\opencode", "$U\.opencode", "$L\Programs\ai.opencode.desktop", "$U\.local\share\opencode", "$U\.cache\opencode", "$L\MetaScience",
  "$U\MetaScience", "$L\R", "$U\Documents\R") { '{0,-8} {1}' -f (Gb $dir), $dir }
'--- R library folders'
foreach ($r in @(Get-ChildItem "$L\R\win-library", "$U\Documents\R\win-library" -Directory -ErrorAction SilentlyContinue)) { '{0,-8} {1}' -f (Gb $r.FullName), $r.FullName }
'--- winget list (this account and machine)'
winget list --accept-source-agreements 2>$null | Select-String 'Git|Node|uv|R for|RStudio|Quarto|OpenCode|Visual Studio Code' | ForEach-Object { $_.Line.Trim() }
'--- PATH (user)'
[Environment]::GetEnvironmentVariable('Path', 'User')
'--- scheduled tasks'
Get-ScheduledTask -TaskName 'MetaScience*' -ErrorAction SilentlyContinue | ForEach-Object TaskName
'--- Python check crash codes in the setup log (d-8fb1bf)'
Get-ChildItem "$env:TEMP\metascience-setup-*.log" -ErrorAction SilentlyContinue | Select-String 'stopped unexpectedly|0xC0000' | ForEach-Object { $_.Line.Trim() }
'--- free C: GB ' + [math]::Round((Get-PSDrive C).Free / 1GB, 2)
'@

# free space and folder sizes before anything is installed
New-Item -ItemType Directory -Force $res | Out-Null
if ($Running -or $UninstallOnly) { if ((VMState) -ne 'running') { VM-Start }; Note "using the VM as it is on disk ($(VMState))" } else { Note (VM-Restore 'student-ready2'); VM-Start }
# the guest-control link sometimes fails after a start (as in run-case.ps1): power-cycle once, then give up
$ga = Wait-GA; if (-not $ga) { Note 'guest additions not ready; power-cycling once'; Note (VM-Cycle); $ga = Wait-GA }
if (-not $ga) { Note 'BLOCKED: guest additions not ready (also after a power-cycle)'; VM-Stop; exit 2 }
if (-not (Wait-Login 'student' 900)) { Note 'BLOCKED: student never logged in'; VM-Stop; exit 2 }
G $measure 'student' 600 | Set-Content -LiteralPath (Join-Path $res 'measure-0-before.txt') -Encoding UTF8
Note "before: $((Get-Content (Join-Path $res 'measure-0-before.txt') -TotalCount 1))"

# the real install, as a student would run it (no snapshot restore: the VM keeps running)
if ($UninstallOnly) { $case = @('finished: True (the install of an earlier run, left on the disk)') }
else { $case = @(& "$PSScriptRoot\run-case.ps1" -Tag "$Tag-setup" -Snapshot '' -SetupArgs $SetupArgs -KeepRunning -MaxMin $MaxMin -UserPrep $UserPrep) }
$case | ForEach-Object { Note "  case> $_" }
# an unfinished setup is still running in the guest and has not copied its pack yet: an uninstall now tests nothing
# (RI2 2026-12-04 ran it anyway: "-File ... setup-windows.ps1 does not exist", exit -196608)
if (-not ($case -match 'finished: True')) {
  G $measure 'student' 900 | Set-Content -LiteralPath (Join-Path $res 'measure-1-unfinished.txt') -Encoding UTF8
  Note 'BLOCKED: the setup did not finish within -MaxMin; no uninstall run'; VM-Stop; exit 3
}
G $measure 'student' 900 | Set-Content -LiteralPath (Join-Path $res 'measure-1-installed.txt') -Encoding UTF8
Note "installed: $((Get-Content (Join-Path $res 'measure-1-installed.txt') -TotalCount 1))"

# the uninstall of everything, in the student's own desktop session (a removal may show a Windows prompt)
$un = @'
$o = 'C:\Users\Public\mstest\out\uninstall'; New-Item -ItemType Directory -Force $o | Out-Null
$env:MS_NO_COUNT = '1'; $env:MS_LOG_ENV = 'local'   # a test run: no anonymous count to the log box
$t0 = Get-Date
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\MetaScience\pack\setup-windows.ps1" -Uninstall -Parts __UNPARTS__ -Yes *> "$o\console.txt"
"exit=$LASTEXITCODE minutes=$([math]::Round(((Get-Date) - $t0).TotalMinutes, 1))" | Set-Content "$o\runner.txt"
Start-Sleep 20   # the uninstaller runs a copy from the temp folder; let it finish
Set-Content "$o\DONE" 'done'
'@
if ($BeforeUninstall) { G $BeforeUninstall 'student' 300 | ForEach-Object { Note "  before-uninstall> $_" } }
$uf = Join-Path $env:TEMP 'un.ps1'; Set-Content -LiteralPath $uf -Value ($un -replace '__UNPARTS__', $UnParts) -Encoding UTF8; Copy-In $uf 'C:\Users\Public\mstest' | Out-Null
# a DONE left from an earlier run with the same name would end the wait at once and report that run's result
# (ND1 2026-12-04: the uninstall 'finished' in 41 s with the previous run's runner.txt)
GA "Remove-Item -LiteralPath 'C:\Users\Public\mstest\out\uninstall' -Recurse -Force -ErrorAction SilentlyContinue" 120 | Out-Null
GA @"
`$a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -EncodedCommand $(Enc-Boot 'C:\Users\Public\mstest\un.ps1')'
`$pr = New-ScheduledTaskPrincipal -UserId 'student' -LogonType Interactive
Register-ScheduledTask -TaskName 'mstest-uninstall' -Action `$a -Principal `$pr -Force | Out-Null
Start-ScheduledTask -TaskName 'mstest-uninstall'; 'uninstall task started'
"@ | ForEach-Object { Note "  $_" }
$t0 = Get-Date
while (((Get-Date) - $t0).TotalMinutes -lt 60) {
  Start-Sleep 30
  if ((G "Test-Path 'C:\Users\Public\mstest\out\uninstall\DONE'" 'vmadmin' 60) -match 'True') { break }
}
Shot "$Tag-uninstall-end"
Copy-Out 'C:\Users\Public\mstest\out\uninstall' $res | Out-Null
Get-Content (Join-Path $res 'uninstall\runner.txt') -ErrorAction SilentlyContinue | ForEach-Object { Note "  uninstall> $_" }
G $measure 'student' 600 | Set-Content -LiteralPath (Join-Path $res 'measure-2-uninstalled.txt') -Encoding UTF8
Note "after uninstall: $((Get-Content (Join-Path $res 'measure-2-uninstalled.txt') -TotalCount 1))"
VM-Stop
Note 'DONE'
