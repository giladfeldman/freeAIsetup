# =============================================================================
#  Meta-science course: one-step setup for Windows 10/11
#  Installs: OpenCode (desktop + command line), Git, Node.js, uv + Python,
#            R + course packages, RStudio, Quarto, VS Code (with its OpenCode, Python and R add-ons);
#            creates %USERPROFILE%\MetaScience;
#            optionally the website tools (GitHub CLI, Vercel, Neon, Railway), Codex and Claude Code;
#            runs a real end-to-end check that uses every installed tool.
#  Safe to run again: it skips what is already installed and repairs the rest.
#
#  Start it by double-clicking install-windows.cmd (recommended), or:
#    powershell -ExecutionPolicy Bypass -File setup-windows.ps1 [-Check] [-Keys] [-Fix] [-DryRun] [-SkipAI]
#                [-Choose] [-Components r,rstudio,quarto,python,node,vscode,web,codex,claude,articles,vibe,consult|all|none] [-Uninstall [-RemoveCourse]]
#  Written for Windows PowerShell 5.1 (the Windows default).
# =============================================================================
param(
  [switch]$Check,     # only run the check (doctor)
  [switch]$Keys,      # add optional free AI keys
  [switch]$DryRun,    # show what would be done, change nothing
  [switch]$SkipAI,    # run the check without calling the AI
  [switch]$NoGui,     # skip RStudio, VS Code and the OpenCode desktop app
  [switch]$Yes,       # do not ask questions
  [switch]$Fix,       # start the AI setup helper on the last setup log
  [switch]$Update,    # check for a newer version of this pack now and install it
  [switch]$Rollback,  # go back to the previous version of this pack
  [switch]$NoAutoUpdate, # accepted and ignored: there is no automatic update check any more (2026-11-24)
  [switch]$FromUpdate, # internal: run by the updater after new files arrived (quiet, no AI check)
  [switch]$Choose,    # ask again which parts to install
  [Alias('Parts')][string]$Components = '', # the parts to install (or with -Uninstall: to remove), without asking: r,rstudio,quarto,python,node,vscode,web,codex,claude,articles,vibe,consult (or all / none)
  [switch]$Uninstall, # remove some or all of what this setup installed (lib\uninstall-windows.ps1)
  [switch]$RemoveCourse # with -Uninstall -Yes: also delete the course folder (otherwise the student is asked)
)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'      # makes downloads much faster in PowerShell 5.1
# uv (Python packages) on slow or crowded Wi-Fi: wait longer per download, fewer at once, retry.
# With uv's defaults (30 s, many parallel downloads) a 12 MB package timed out in the VM test.
$env:UV_HTTP_TIMEOUT = '300'; $env:UV_CONCURRENT_DOWNLOADS = '4'; $env:UV_HTTP_RETRIES = '5'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

# OpenCode: $OpenCodePin is the version this pack downloads (its files are checked against the signer below);
# $OpenCodeMin is the lowest one already on the computer that it accepts. A copy from $OpenCodeMin on stays as it is:
# OpenCode updates itself (its own updater; it recognises only a copy in %USERPROFILE%\.opencode\bin, so that is where
# the pack puts it), and replacing a copy that works could fail while it is running (Windows locks it) or where GitHub
# is blocked. OpenCode's server refuses free models to 1.x.
$OpenCodeMin = '2.4.2'
$OpenCodePin = '2.6.6'
$ScriptDir0 = Split-Path -Parent $MyInvocation.MyCommand.Path
$SetupVersion = if (Test-Path -LiteralPath (Join-Path $ScriptDir0 'VERSION')) { (Get-Content -LiteralPath (Join-Path $ScriptDir0 'VERSION') -TotalCount 1).Trim() } else { 'dev' }
$PackDir   = Join-Path $env:LOCALAPPDATA 'MetaScience\pack'      # installed copy of this pack (updated by hand: -Update)
$PackItems = @('install-windows.cmd', 'setup-windows.ps1', 'setup-mac.sh', 'VERSION', 'lib', 'course-kit', 'doctor', 'guide', 'update')
$UpdateTask = 'MetaScience pack update'   # the daily task of setups before 2026-11-24; every run now removes it
# What this setup remembers for this account: the chosen parts and a record of what it installed (tests: MS_STATE_DIR)
$StateDir  = if ($env:MS_STATE_DIR) { $env:MS_STATE_DIR } else { Join-Path $env:LOCALAPPDATA 'MetaScience' }
$CourseDir = if ($env:METASCIENCE_DIR) { $env:METASCIENCE_DIR } else { Join-Path $env:USERPROFILE 'MetaScience' }
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$KitDir    = Join-Path $ScriptDir 'course-kit'
$script:RunStart = (Get-Date).AddSeconds(-2)   # a folder created after this was made by this run (PATH folders, d-c97c73)
$LogFile   = Join-Path $env:TEMP ("metascience-setup-{0}-{1}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), ([guid]::NewGuid().ToString('N').Substring(0, 6)))
$RPackages = 'rmarkdown knitr readr dplyr tidyr ggplot2 metafor statcheck irr here mcptools'
$script:Failed = 0
if ($FromUpdate) { $Yes = $true }
# The check writes its rows for the result message only in a run that sends one (lib/course_setup.py); any other
# run (-Check, -Keys, a dry run, MS_NO_COUNT) leaves no such file behind (Sol review 2026-11-24).
if (-not ($Check -or $Keys -or $DryRun -or $env:MS_NO_COUNT)) { $env:MS_RESULT_ROWS = '1' } else { Remove-Item Env:\MS_RESULT_ROWS -ErrorAction SilentlyContinue }

# ---------- output helpers ---------------------------------------------------
# another program reading the log (antivirus, an editor) can lock it for a moment: retry, never stop the setup
function Log($t)  { for ($i = 0; $i -lt 5; $i++) { try { Add-Content -LiteralPath $LogFile -Value $t -Encoding UTF8 -ErrorAction Stop; return } catch { Start-Sleep -Milliseconds 200 } } }
function Say($t)  { Write-Host $t; Log $t }
function Step($t) { Say ''; Write-Host "== $t ==" -ForegroundColor Cyan; Log "== $t ==" }
# Every step's result is also kept in $script:Rows (status, item, detail) for the anonymous result message (Send-Result).
$script:Rows = New-Object System.Collections.ArrayList
function Row($s, $i, $d) { [void]$script:Rows.Add(@($s, "$i", "$d")) }
function Ok($i, $d = '')   { Write-Host '  OK    ' -ForegroundColor Green -NoNewline; Write-Host "$i  $d"; Log "OK $i $d"; Row 'OK' $i $d }
function Warn($i, $d = '') { Write-Host '  WARN  ' -ForegroundColor Yellow -NoNewline; Write-Host "$i  $d"; Log "WARN $i $d"; Row 'WARN' $i $d }
function Fail($i, $d = '') { Write-Host '  FAIL  ' -ForegroundColor Red -NoNewline; Write-Host "$i  $d"; Log "FAIL  $i  $d"; $script:Failed++; Row 'FAIL' $i $d }
function Skip($i, $d = 'not chosen') { Write-Host '  SKIP  ' -ForegroundColor DarkGray -NoNewline; Write-Host "$i  $d"; Log "SKIP $i $d"; Row 'SKIP' $i $d }
function Have($n) { [bool](Get-Command $n -ErrorAction SilentlyContinue) }
function OpenCode-Version($text) {   # 'X.Y.Z' from "1.19.5" (OpenCode 1.x) or "opencode v2.4.2" (2.x); '' for anything else
  if ("$text".Trim() -match '^(?:opencode\s+)?v?(\d+)\.(\d+)\.(\d+)(?![.\d])') { return "$([int]$Matches[1]).$([int]$Matches[2]).$([int]$Matches[3])" }
  return ''
}
function OpenCode-AtLeast($v) { if (-not $v) { return $false }; return ([version]"$v" -ge [version]$OpenCodeMin) }
function OpenCode-BinDir { Join-Path $env:USERPROFILE '.opencode\bin' }   # the only place OpenCode's own updater recognises
# the first output line that is a version (d-1716fb: a notice printed before the version line made a newer OpenCode
# unreadable, and the setup then replaced it with the older pinned one)
function OpenCode-ExeVersion($exe) { try { foreach ($l in @((& $exe --version) 2>$null)) { $v = OpenCode-Version $l; if ($v) { return $v } }; return '' } catch { return '' } }
function OpenCode-DesktopEntries {   # the OpenCode entries of Windows' list of programs (this account's and the computer's)
  @(Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction SilentlyContinue |
    ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object { $_.DisplayName -like 'OpenCode*' })
}
function Desktop-IsCurrent($e) {   # one OpenCode entry of Windows' list of programs: is it the desktop app 2.x at the minimum or newer?
  $v = OpenCode-Version "$($e.DisplayVersion)"
  if (-not $v -and "$($e.DisplayName)" -match '(\d+\.\d+\.\d+)') { $v = OpenCode-Version $Matches[1] }
  if ($v) { return (OpenCode-AtLeast $v) }
  # no version to read: only the 2.x app's own folder counts as current (it updates itself)
  return ("$($e.QuietUninstallString) $($e.UninstallString) $($e.InstallLocation)" -match '\\ai\.opencode\.desktop\\')
}

# What this setup itself installed, one line each: part <TAB> kind <TAB> target. The uninstall (lib\uninstall-windows.ps1)
# removes only what is listed here, so software that was on this computer before the setup is never touched.
function Record-Install($part, $kind, $target) {
  if ($DryRun -or -not $target) { return }
  $line = "$part`t$kind`t$target"
  try {
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    $f = Join-Path $StateDir 'installed.tsv'
    if (-not ((Test-Path -LiteralPath $f) -and (@(Get-Content -LiteralPath $f -Encoding UTF8) -contains $line))) {
      Add-Content -LiteralPath $f -Value $line -Encoding UTF8
    }
  } catch {
    Log "could not record '$line': $_"
    if (-not $script:RecordWarned) { $script:RecordWarned = $true; Warn 'Record of what was installed' "could not write installed.tsv in $StateDir, so the uninstall will not remove everything (first: $kind $target)" }
  }
}
function Was-There($dir, $done) {
  # Was this program folder there before this run (the student's, never recorded)? Not when it lacks its finished
  # program ($done) and this setup ran here before: then an earlier run of the setup failed part-way and left it
  # (d-37c8cf), and a new failure records it so the uninstall removes it. On the setup's first run here any folder
  # found is the student's.
  if (-not (Test-Path -LiteralPath $dir)) { return $false }
  # not there when this tool's winget try began: that try made it, then failed (d-026edc a)
  if ($null -ne $script:SeenBefore -and $script:SeenBefore -notcontains $dir) { Log "$dir was made by this run's winget try: counted as this setup's"; return $false }
  if ($script:RunMode -eq 'first' -or (Test-Path -LiteralPath (Join-Path $dir $done))) { return $true }
  Log "$dir is there without $done, left by an earlier run of this setup: counted as this setup's"; return $false
}
function Direct-Dirs {   # the folders the direct routes install into that are here now (taken before each winget try)
  $p = Join-Path $env:LOCALAPPDATA 'Programs'
  @(@('Quarto', 'RStudio', 'MinGit', 'Microsoft VS Code') | ForEach-Object { Join-Path $p $_ }) +
    @(Get-ChildItem -LiteralPath (Join-Path $p 'R') -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) |
    Where-Object { Test-Path -LiteralPath $_ }
}
function Arp-Names {   # Windows' list of installed programs (its uninstall entries), this account's and the computer's
  @(foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall',
                   'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
    Get-ChildItem -LiteralPath $k -ErrorAction SilentlyContinue | ForEach-Object { $_.PSChildName } })
}
function Arp-Grew {   # a program was added to Windows' list since this winget try began
  @(Arp-Names | Where-Object { $script:ArpBefore -notcontains $_ }).Count -gt 0
}
function Stop-Tree($p) {
  # a program that ran out of time, and every program it started: an installer's own child could otherwise go on and
  # finish after the setup had looked (d-026edc c)
  try { $null = & (Join-Path $env:SystemRoot 'System32\taskkill.exe') /PID $p.Id /T /F 2>&1 } catch { Log "taskkill failed: $_" }
  try { if (-not $p.HasExited) { $p.Kill() } } catch {}
}
function Record-Leftover($part, $kind, $dir, $wasThere) {
  # A direct install that failed or ran out of time can leave its folder, whole or in part (VM 2026-12-04: the OpenCode
  # app's installer was cut off after 10 minutes and left 0.34 GB that the uninstall did not know of). A folder this run
  # made is recorded, so the uninstall removes it; a folder that was there before the run is never recorded.
  if ($DryRun -or $wasThere -or -not (Test-Path -LiteralPath $dir)) { return }
  Record-Install $part $kind $dir; Log "a failed install left $dir; recorded, so the uninstall removes it"
}

# Folders the setup's own steps make outside any installer's files (d-abbcf5; the Mac's side_dirs, real Macs
# 2026-12-04). The two named metascience are the setup's by name (its AI keys and free-model list; the AI switch's
# state, written when OpenCode runs later): recorded when missing. The others only when this run made them:
# matplotlib's font cache (the Python check), uv's roaming folder (the Pythons it downloads) and its local one (cache).
function Side-Dirs {
  @((Join-Path $env:USERPROFILE '.config\metascience'), (Join-Path $env:USERPROFILE '.local\state\metascience'),
    (Join-Path $env:USERPROFILE '.matplotlib'), (Join-Path $env:APPDATA 'uv'), (Join-Path $env:LOCALAPPDATA 'uv'))
}
function Record-Side($when) {   # 'before' the installs (the setup's own folders) | 'after' the check (anything this run made)
  foreach ($d in Side-Dirs) {
    if ($script:SideBefore -contains $d) { continue }
    if (($when -eq 'before' -and $d -like '*\metascience') -or ($when -eq 'after' -and (Test-Path -LiteralPath $d))) { Record-Install 'core' 'dir' $d }
  }
}

function Refresh-Path {
  # pick up PATH changes made by installers, without restarting the window
  $m = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  $u = [Environment]::GetEnvironmentVariable('Path', 'User')
  $env:Path = "$m;$u"
}
function Get-UserPathRaw {
  # the user PATH exactly as stored (keeps entries like %USERPROFILE%\... unexpanded)
  $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
  if (-not $k) { return '' }
  $v = $k.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames); $k.Close()
  return [string]$v
}
function Set-UserPathRaw([string]$value) { Set-UserEnvRaw 'Path' $value }
function Get-UserEnvRaw([string]$name) {   # one setting of this account's environment exactly as stored (TEMP, TMP)
  $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
  if (-not $k) { return '' }
  $v = $k.GetValue($name, '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames); $k.Close()
  return [string]$v
}
function Set-UserEnvRaw([string]$name, [string]$value) {
  $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
  $k.SetValue($name, $value, [Microsoft.Win32.RegistryValueKind]::ExpandString); $k.Close()
  try {   # tell Windows, so programs started from the Start menu see the change without logging out
    if (-not ('MsSetup.Env' -as [type])) {
      Add-Type -Namespace MsSetup -Name Env -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Auto)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, UIntPtr w, string l, uint f, uint t, out UIntPtr r);'
    }
    $r = [UIntPtr]::Zero; [void][MsSetup.Env]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$r)
  } catch { Log "$name broadcast failed: $_" }
}
function Split-PathList([string]$value) {
  # one entry per folder; also splits entries that an older setup version glued together without ';'
  $out = @()
  foreach ($e in $value.Split(';')) {
    $e = $e.Trim(); if (-not $e) { continue }
    $out += [regex]::Split($e, '(?<=[^;])(?=[A-Za-z]:\\)')
  }
  return $out
}
function Repair-UserPath {
  $raw = Get-UserPathRaw; if (-not $raw) { return }
  $seen = @{}; $new = @()
  foreach ($d in @(Split-PathList $raw)) { $k = $d.TrimEnd('\').ToLowerInvariant(); if (-not $seen.ContainsKey($k)) { $seen[$k] = $true; $new += $d } }
  $fixed = $new -join ';'
  $plain = @($raw.Split(';') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join ';'
  if ($fixed -ne $plain) {      # only real problems (glued or repeated entries); an empty entry or trailing ';' is harmless
    Log "user PATH before repair: $raw"
    if ($DryRun) { Say '  [dry-run] repair the user PATH list (glued or duplicate entries)'; return }
    Set-UserPathRaw $fixed; Say '  Repaired the PATH list of this account (some entries were glued together or repeated).'
  }
}
function Add-UserPath($dir, $part = 'core') {   # $part: which part of the setup the PATH entry belongs to (uninstall)
  if (-not (Test-Path -LiteralPath $dir)) { return }
  $pathParts = @(Split-PathList (Get-UserPathRaw))      # @() matters: one entry must stay a list, not become a string
  $have = @($pathParts | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLowerInvariant() })
  if ($have -notcontains $dir.TrimEnd('\').ToLowerInvariant()) {
    if ($DryRun) { Say "  [dry-run] add $dir to your PATH"; return }
    Set-UserPathRaw ((@($pathParts) + @($dir)) -join ';')
    Log "added to user PATH: $dir"
    Record-Install $part 'path' $dir
    # made by this run: the uninstall may remove it once empty (a folder the student already had is never removed)
    if ((Get-Item -LiteralPath $dir).CreationTime -ge $script:RunStart) { Record-Install $part 'pathdir' $dir }
  }
  if (($env:Path.Split(';')) -notcontains $dir) { $env:Path = "$dir;$env:Path" }
}
function Download($url, $dest) {
  for ($i = 1; $i -le 3; $i++) {
    try { Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -UserAgent 'MetaScience-setup'; return $true }
    catch { Log "download attempt $i failed: $url $_"; Start-Sleep -Seconds 5 }
  }
  if ($url -match '^https://(github\.com|[a-z0-9.-]*githubusercontent\.com)/' -and $script:Blocked -notcontains 'github.com') {
    $script:Blocked += 'github.com'   # GitHub is down or blocked right now: later steps go straight to the other sources
    Warn 'GitHub' 'downloads from GitHub are failing right now; using other download sites where they exist'
  }
  return $false
}
# Who signs each program this setup downloads straight from its maker (read from the real downloads, 2026-11-16).
# Windows checks that the signature is intact and comes from a certificate it trusts; the setup also checks the name,
# so a program that is signed, but by someone else, is not run or kept (d-4e90ed). The R installer is signed by a
# member of the R Core Team in person: if CRAN changes the signer, the R step fails and names the new signer.
$Signers = @{
  'VS Code' = @('Microsoft Corporation'); 'R' = @('Martyn Plummer'); 'RStudio' = @('Posit Software, PBC')
  'Quarto' = @('Posit Software, PBC'); 'Git' = @('Johannes Schindelin'); 'uv' = @('OpenAI OpCo, LLC')
  'OpenCode' = @('Anomaly Innovations, Inc https://anoma.ly/'); 'Node.js' = @('OpenJS Foundation')
}
function Signed-By($file, $name) {   # $true when $file carries an intact, trusted signature by $name's maker
  if ($DryRun) { return $true }
  try { $s = Get-AuthenticodeSignature -LiteralPath $file } catch { Log "signature check failed: $file $_"; return $false }
  $who = if ($s.SignerCertificate) { $s.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false) } else { '' }
  Log "signature of ${file}: $($s.Status), signed by '$who'"
  return ("$($s.Status)" -eq 'Valid' -and $Signers[$name] -contains $who)
}
function Not-Signed($name, $file, $label = $name) {   # the message when a download fails the check; the file is deleted
  Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
  Warn $label "the download is not signed by $($Signers[$name] -join ' or '), so it was not used (see $LogFile)"
}
function Run-Native($exe, [string[]]$argList, $timeoutSec = 1800) {
  # run a program, log its output, return its exit code (or 124 on timeout)
  if ($DryRun) { Say "  [dry-run] $exe $($argList -join ' ')"; return 0 }
  Log "> $exe $($argList -join ' ')"
  $out = Join-Path $env:TEMP ("ms-out-{0}.txt" -f [guid]::NewGuid())
  $err = "$out.err"
  try {
    $p = Start-Process -FilePath $exe -ArgumentList $argList -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
    $null = $p.Handle   # without this line PowerShell 5.1 loses the exit code
    if (-not $p.WaitForExit($timeoutSec * 1000)) { Stop-Tree $p; Log 'TIMEOUT'; return 124 }
    $p.WaitForExit()
    foreach ($f in @($out, $err)) { if (Test-Path -LiteralPath $f) { Get-Content -LiteralPath $f -Encoding UTF8 | ForEach-Object { Log $_ }; Remove-Item -LiteralPath $f -Force } }
    if ($null -eq $p.ExitCode) { Log 'exit code unavailable'; return -999 }
    return $p.ExitCode
  } catch { Log "could not start $exe : $_"; return 126 }
}
function Winget-Install($id) {
  # --no-upgrade: if winget sees ANY installed version (even one for another account), it must not touch it.
  # Without it, "winget install" silently upgrades: it UNINSTALLS the existing version first.
  $base = @('install', '--id', $id, '--exact', '--silent', '--no-upgrade', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity', '--source', 'winget')
  $scopes = @(@('--scope', 'user'), @())   # first try an install just for this account (no admin needed)
  # RStudio: winget's "--scope user" run never finishes (VM test: cut off after 60 min), while the normal run
  # installs it for the current user anyway (/currentuser) without admin. So skip straight to the normal run.
  if ($id -eq 'Posit.RStudio') { $scopes = @(, @()) }
  # uv and Quarto: the all-users run pops up an admin prompt (VM test 2026-11-09, student account). Their direct
  # download installs for this account with no prompt, so after the per-account try, go straight there.
  # VS Code: its all-users installer needs admin rights too, and its per-account installer (winget lists both) is all a
  # student needs.
  # Node.js: winget has only its all-users installer, which asks for admin rights (production 2026-12-03: a student
  # clicked No and got no Node.js); its zip installs for this account with no prompt (Install-NodeDirect, d-1c0491).
  if ($id -in 'astral-sh.uv', 'Posit.Quarto', 'Microsoft.VisualStudioCode', 'OpenJS.NodeJS.LTS') { $scopes = @(, @('--scope', 'user')) }
  # A try that runs out of time may still have installed the program (VM 2026-12-04: Git's per-account run was cut off
  # after 60 min with Git in place, and the next run said "already installed"). Remembered, so that program still counts
  # as this setup's (installed.tsv) and the uninstall removes it.
  $script:WingetTimedOut = $false
  $script:ArpBefore = @(Arp-Names)
  foreach ($scope in $scopes) {
    for ($try = 1; $try -le 4; $try++) {
      $code = Run-Native 'winget' ($base + $scope) 3600   # RStudio alone is ~500 MB: on shared class Wi-Fi 30 min is not enough
      if ($code -eq 124) { $script:WingetTimedOut = $true }
      # winget updates itself in the background (Microsoft Store); while it does, it cannot be started for
      # a minute or two ("The file cannot be accessed by the system"). Wait and try again.
      if ($code -ne 126) { break }
      Log "winget could not be started (try $try); waiting 45 s"; Start-Sleep -Seconds 45; Refresh-Path
    }
    # 0 = installed; 0x8A15002B (no applicable upgrade) and 0x8A150061 (already installed) also count as done
    # only exit 0 means THIS run installed it; "already installed" must never reach installed.tsv, or the uninstall
    # would later remove a program that was here before the setup
    # after a timed-out try, "already installed" is this setup's only when Windows' list of programs grew meanwhile: a
    # program the student had (that Find-Tool missed) adds nothing to it (d-026edc e)
    if ($code -eq 0 -or $code -eq -1978335189 -or $code -eq -1978335135) { $script:WingetFresh = ($code -eq 0 -or ($script:WingetTimedOut -and (Arp-Grew))); Refresh-Path; return $true }
    Log "winget $id $($scope -join ' ') exit $code"
    # 0x8A15010C: the student clicked No on Windows' admin question (installer exit 1602); the message says so
    if ($code -eq -1978334964) { $script:WingetCancelled = $true }
  }
  return $false
}
function Install-QuartoDirect {
  # Second route for Quarto: its official zip, unpacked into this account's own Programs folder.
  # Needed because Quarto's Windows installer only installs for the whole computer, which a
  # standard (non-admin) account cannot do. Sources: quarto.org (which sends the download on to GitHub, checked
  # 2026-11-13), then GitHub, then the Quarto inside RStudio (Install-QuartoFromRStudio).
  # Returns the folder that holds quarto.exe, or $null.
  $dest = Join-Path $env:LOCALAPPDATA 'Programs\Quarto'
  $had = Was-There $dest 'bin\quarto.exe'
  $zip = Join-Path $env:TEMP 'quarto-win.zip'
  $urls = @('https://quarto.org/download/latest/quarto-win.zip')
  if ($script:Blocked -notcontains 'github.com') {
    $ver = '1.11.9'   # fallback if the latest version cannot be looked up
    try {
      $rq = [Net.HttpWebRequest]::Create('https://github.com/quarto-dev/quarto-cli/releases/latest')
      $rq.AllowAutoRedirect = $false; $rq.UserAgent = 'MetaScience-setup'; $rq.Timeout = 20000
      $rs = $rq.GetResponse(); $loc = $rs.Headers['Location']; $rs.Close()
      if ($loc -match '/tag/v([0-9.]+)$') { $ver = $Matches[1] }
    } catch { Log "Quarto latest version lookup failed: $_" }
    $urls += "https://github.com/quarto-dev/quarto-cli/releases/download/v$ver/quarto-$ver-win.zip"
  }
  Say '  Downloading Quarto for this account only (about 140 MB)...'
  foreach ($u in $urls) {
    if (-not (Download $u $zip)) { continue }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    $code = if (Test-Path -LiteralPath $tar) { Run-Native $tar @('-xf', "`"$(Plain-Arg $zip)`"", '-C', "`"$(Plain-Arg $dest)`"") 900 } else { 1 }
    if ($code -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $dest 'bin\quarto.exe'))) {
      try { Expand-Archive -LiteralPath $zip -DestinationPath $dest -Force } catch { Log "Quarto unpack failed: $_" }
    }
    Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    $q = Join-Path $dest 'bin\quarto.exe'
    if ((Test-Path -LiteralPath $q) -and -not (Signed-By $q 'Quarto')) { Not-Signed 'Quarto' $q; Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue; continue }
    if (Test-Path -LiteralPath $q) { return (Join-Path $dest 'bin') }
  }
  Record-Leftover 'quarto' 'dir' $dest $had
  return (Install-QuartoFromRStudio)
}
function Install-QuartoFromRStudio {
  # Quarto without GitHub (d-e4a52e; networks that block GitHub, common in mainland China): RStudio ships a whole
  # Quarto inside it (resources\app\bin\quarto), and RStudio comes from Posit's own server. Use the one in an
  # installed RStudio; otherwise download RStudio's zip and unpack only that Quarto. Returns its bin folder, or $null.
  $rs = Find-Tool (Tool-Def 'RStudio')
  if ($rs) {
    $q = Join-Path $rs 'resources\app\bin\quarto\bin'
    if (Test-Path -LiteralPath (Join-Path $q 'quarto.exe')) { Log "Quarto: the one inside RStudio ($q)"; return $q }
  }
  $dest = Join-Path $env:LOCALAPPDATA 'Programs\Quarto'
  $had = Was-There $dest 'bin\quarto.exe'
  $zip = Join-Path $env:TEMP 'rstudio-win.zip'
  $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
  if (-not (Test-Path -LiteralPath $tar)) { Log 'Quarto from RStudio: tar.exe missing'; return $null }
  Say '  Downloading Quarto as part of RStudio''s download (about 700 MB, from Posit; only Quarto is kept)...'
  foreach ($u in (RStudio-ZipUrls)) {
    if (-not (Download $u $zip)) { continue }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $code = Run-Native $tar @('-xf', "`"$(Plain-Arg $zip)`"", '-C', "`"$(Plain-Arg $dest)`"", '--strip-components', '4', 'resources/app/bin/quarto/*') 1800
    Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    $q = Join-Path $dest 'bin\quarto.exe'
    if ((Test-Path -LiteralPath $q) -and -not (Signed-By $q 'Quarto')) { Not-Signed 'Quarto' $q; Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue; continue }
    if (Test-Path -LiteralPath $q) { Log "Quarto unpacked from $u"; return (Join-Path $dest 'bin') }
    Log "Quarto from RStudio's zip: not unpacked (tar exit $code)"
  }
  Record-Leftover 'quarto' 'dir' $dest $had
  return $null
}
function RStudio-ZipUrls {   # Posit's own server (not GitHub), then its Amazon copy
  $urls = @()
  try {
    $j = Invoke-RestMethod -Uri 'https://www.rstudio.com/wp-content/downloads.json' -UseBasicParsing -UserAgent 'MetaScience-setup' -TimeoutSec 30
    $a = $j.rstudio.open_source.stable.desktop.archive.windows
    if ($a.url) { $urls += $a.url }; if ($a.s3_url) { $urls += $a.s3_url }
  } catch { Log "RStudio version lookup failed: $_" }
  if (-not $urls.Count) { $urls = @('https://download1.rstudio.org/electron/windows/RStudio-2026.11.0-203.zip',
                                    'https://s3.amazonaws.com/rstudio-desktop/electron/windows/RStudio-2026.11.0-203.zip') }
  return $urls
}
function Install-RStudioDirect {
  # Second route for RStudio: Posit's official zip (no installer), unpacked into this account's own Programs
  # folder, plus a Start-menu entry. Needs no admin and no winget (winget often cannot start for minutes on a
  # fresh laptop, and RStudio's installer only installs for the whole computer).
  $dest = Join-Path $env:LOCALAPPDATA 'Programs\RStudio'
  $had = Was-There $dest 'rstudio.exe'
  $urls = RStudio-ZipUrls
  $zip = Join-Path $env:TEMP 'rstudio-win.zip'
  Say '  Downloading RStudio for this account only (about 700 MB; on slow Wi-Fi this can take 20 minutes)...'
  foreach ($u in $urls) {
    if (-not (Download $u $zip)) { continue }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    $code = if (Test-Path -LiteralPath $tar) { Run-Native $tar @('-xf', "`"$(Plain-Arg $zip)`"", '-C', "`"$(Plain-Arg $dest)`"") 1800 } else { 1 }
    if ($code -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $dest 'rstudio.exe'))) {
      try { Expand-Archive -LiteralPath $zip -DestinationPath $dest -Force } catch { Log "RStudio unpack failed: $_" }
    }
    Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    $exe = Join-Path $dest 'rstudio.exe'
    if ((Test-Path -LiteralPath $exe) -and -not (Signed-By $exe 'RStudio')) {
      Not-Signed 'RStudio' $exe; Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue; continue
    }
    if (Test-Path -LiteralPath $exe) {
      try {   # Start-menu entry for this account, so students find RStudio as usual
        $lnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'RStudio.lnk'
        $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk); $s.TargetPath = $exe; $s.WorkingDirectory = $dest; $s.Save()
      } catch { Log "RStudio shortcut failed: $_" }
      return $true
    }
  }
  Record-Leftover 'rstudio' 'dir' $dest $had
  return $false
}

# ---------- VS Code and its add-ons (owner request 2026-11-16) ------------------------------------------------------
# The add-ons the course uses. sst-dev.opencode is OpenCode's own (github.com/anomalyco/opencode, sdks/vscode): it opens
# a terminal in VS Code and starts the OpenCode this setup installed, with the same free models and settings
# (its button at the top right of an open file). ms-python.python is Microsoft's, and brings Pylance, the Python debugger and Python Environments with it.
# reditorsupport.r (the R add-on, brings R Syntax) only with the R part: it needs R, and the languageserver R package,
# which the R package step then adds (without it the add-on keeps asking to install it).
# Each add-on's version is the one this release was tested with: an older one is updated (owner, 2026-11-16: "only
# installs/updates them if not installed/outdated"). VS Code itself is never upgraded.
$CodeExtensions = @('sst-dev.opencode', 'ms-python.python', 'reditorsupport.r')
$CodeMinVersions = @{ 'sst-dev.opencode' = '1.0.0'; 'ms-python.python' = '2026.10.0'; 'reditorsupport.r' = '3.4.0' }
$CodeNames = @{ 'sst-dev.opencode' = 'OpenCode'; 'ms-python.python' = 'Python'; 'reditorsupport.r' = 'R' }
function Code-Wanted { @($CodeExtensions | Where-Object { $_ -ne 'reditorsupport.r' -or (Has-Part 'r') }) }
function Code-DataDirs { @((Join-Path $env:USERPROFILE '.vscode'), (Join-Path $env:APPDATA 'Code')) }   # add-ons; settings
# tests: MS_TEST_CODE_DIR gives VS Code a scratch add-on and settings folder, so a test never touches a real VS Code
function Code-Iso { if ($env:MS_TEST_CODE_DIR) { @('--extensions-dir', "`"$(Join-Path $env:MS_TEST_CODE_DIR 'ext')`"", '--user-data-dir', "`"$(Join-Path $env:MS_TEST_CODE_DIR 'data')`"") } else { @() } }
function Code-Extensions($code) {   # the add-ons VS Code has: lower-case id -> version; $null when VS Code did not answer
  $iso = @(Code-Iso | ForEach-Object { $_.Trim('"') })
  $out = @((& $code @iso --list-extensions --show-versions) 2>$null)
  if ($LASTEXITCODE -ne 0) { Log "code --list-extensions exit $LASTEXITCODE"; return $null }
  $h = @{}
  foreach ($l in $out) { if ("$l".Trim().ToLowerInvariant() -match '^([a-z0-9-]+\.[a-z0-9-]+)@(\S+)$') { $h[$Matches[1]] = $Matches[2] } }
  $h
}
function Older-Than($have, $need) {   # $true only when both read as versions and $have is lower; unreadable = leave it
  $a = $null; $b = $null
  if (-not [version]::TryParse(($have -replace '[-+].*$', ''), [ref]$a) -or -not [version]::TryParse($need, [ref]$b)) { return $false }
  $a -lt $b
}
function Code-Cli($dir) {
  # VS Code's own code.cmd. A "code" on PATH can be something else (another editor's copy, a script), so each
  # candidate's --help must start with VS Code's own name: VS Code prints its product name there ("Visual Studio Code
  # 1.139.1", from its product.json nameLong), an editor built from VS Code prints its own (d-a09ebb). Then VS Code's
  # standard folders are tried.
  $c = @((Join-Path $dir 'code.cmd'), (Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\bin\code.cmd'),
         (Join-Path $env:ProgramFiles 'Microsoft VS Code\bin\code.cmd'))
  foreach ($p in $c) { if (Is-VSCodeCli $p) { return $p } }
  $null
}
function Is-VSCodeCli($p) {   # true when $p is VS Code's own code command (its --help starts with VS Code's name)
  if (-not $p -or -not (Test-Path -LiteralPath $p)) { return $false }
  $v = @((& $p --help) 2>$null | Select-Object -First 1)
  if ("$v" -match '^Visual Studio Code( - Insiders)? \d+\.\d+') { return $true }
  Log "not VS Code's code command (its --help starts '$v', not 'Visual Studio Code'): $p"
  $false
}
# What each tool answers to --version (read from each tool, 2026-12-03). A command name alone can belong to another
# program (VS Code's "code" was taken by another editor, d-b3f7bf); these are checked by their answer (d-adf45b).
$ToolIds = @{ node = '^v\d+\.\d+'; gh = '^gh version \d'; codex = '^codex-cli \d'; vercel = '^Vercel CLI \d'
              neonctl = '^\d+\.\d+\.\d+$'; railway = '^railway(-cli)? \d'; claude = '^\d+\.\d+\.\d+ \(Claude Code\)'
              vibe = '(^|[\\/])vibe(\.exe)? \d+\.\d+\.\d+$' }   # older ones put their Python and folder first
function Is-Tool($n) {   # $n is on PATH and answers --version as that tool (any of its first 5 lines)
  if (-not (Have $n)) { return $false }
  if (-not $ToolIds.ContainsKey($n)) { return $true }
  $out = @(try { & $n --version 2>&1 | Select-Object -First 5 | ForEach-Object { "$_".Trim() } } catch { "$_" })
  if (@($out | Where-Object { $_ -match $ToolIds[$n] }).Count) { return $true }
  Log "not $n itself: '$n --version' said '$(@($out)[0])' ($((Get-Command $n | Select-Object -First 1).Source))"
  $false
}
function Not-Tool($n, $name) {   # the name is taken by another program: say so, leave it, add nothing over it
  Warn $name "a program called $n is already on this computer but it is not $name (it does not answer like $name), so it was left as it is and $name was not added; see $LogFile"
}
function Recorded-Exts {   # the add-ons an earlier run of this setup added (installed.tsv)
  $f = Join-Path $StateDir 'installed.tsv'
  @(if (Test-Path -LiteralPath $f) { Get-Content -LiteralPath $f | Where-Object { $_ -match "^vscode`tvsext`t" } | ForEach-Object { ($_ -split "`t")[2].ToLowerInvariant() } })
}
function Install-VSCodeDirect {
  # Second route for VS Code (winget often cannot start for minutes on a fresh laptop): Microsoft's own per-account
  # installer, the one winget uses too. Installs into this account's Programs folder; no admin. Returns that folder.
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'win32-arm64-user' } else { 'win32-x64-user' }
  $exe = Join-Path $env:TEMP 'VSCodeUserSetup.exe'
  Say '  Downloading VS Code for this account only (about 290 MB, from Microsoft; on slow Wi-Fi 10 minutes or more)...'
  if (-not (Download "https://update.code.visualstudio.com/latest/$arch/stable" $exe)) { return $null }
  if (-not (Signed-By $exe 'VS Code')) { Not-Signed 'VS Code' $exe; return $null }
  $dir = Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code'
  $had = Was-There $dir 'bin\code.cmd'
  $code = Run-Native $exe @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/MERGETASKS=!runcode') 1800
  Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
  if ($code -eq 0 -and (Test-Path -LiteralPath (Join-Path $dir 'bin\code.cmd'))) { return $dir }
  Log "VS Code installer exit $code"; Record-Leftover 'vscode' 'inno' $dir $had; return $null
}
function Install-CodeExtensions {
  # Checks each add-on the course uses: a missing one is added, one older than the version this release was tested
  # with is updated (--force fetches the newest that this VS Code can run), one that is fine is left alone. Only the
  # add-ons this setup added are recorded (with the ones they brought), so the uninstall removes those and never the
  # student's own, even one the setup updated.
  $dir = Find-Tool (Tool-Def 'VS Code')
  if (-not $dir) { return }   # VS Code itself failed above, and said so
  $want = @(Code-Wanted)
  $names = ($want | ForEach-Object { $CodeNames[$_] }) -join ', '
  if ($DryRun) { Say "  [dry-run] add the VS Code add-ons that are missing or too old: $($want -join ', ')"; return }
  $code = Code-Cli $dir
  if (-not $code) { Fail 'VS Code add-ons' "VS Code's code command was not found or did not answer; see $LogFile"; return }
  $have = Code-Extensions $code
  if ($null -eq $have) { Fail 'VS Code add-ons' "VS Code could not list its add-ons; see $LogFile"; return }
  $ours = @(Recorded-Exts); $added = @(); $updated = @()
  foreach ($e in $want) {
    $v = $have[$e]
    if ($v -and -not (Older-Than $v $CodeMinVersions[$e])) { continue }
    $args2 = @(Code-Iso) + @('--install-extension', $e) + @(if ($v) { '--force' })
    $rc = Run-Native $code $args2 900
    $now = Code-Extensions $code
    if ($null -eq $now) { $now = @{} }
    if (-not $now[$e]) {   # reported below
      # a missing add-on whose install ran out of time may still land later: recorded, so the uninstall removes it
      # (removing one that never came is harmless; d-026edc d)
      if ($rc -eq 124 -and -not $v -and $ours -notcontains $e) { Record-Install 'vscode' 'vsext' $e; $ours += $e; Log "VS Code add-on $e ran out of time: recorded" }
      continue
    }
    if ($v) { Log "VS Code add-on $e updated from $v to $($now[$e])"; $updated += $e }
    else { $added += $e }
    # what this step brought (a missing add-on's companions, or new ones an update of an add-on this setup added
    # brings) is recorded; companions an update of the student's own add-on brings belong with that add-on
    if (-not $v -or $ours -contains $e) { foreach ($k in $now.Keys) { if (-not $have.ContainsKey($k) -and $ours -notcontains $k) { Record-Install 'vscode' 'vsext' $k; $ours += $k } } }
    $have = $now
  }
  $missing = @($want | Where-Object { -not $have[$_] })
  $old = @($want | Where-Object { $have[$_] -and (Older-Than $have[$_] $CodeMinVersions[$_]) })
  if ($missing.Count) { Fail 'VS Code add-ons' "could not add $($missing -join ', ') (the add-on store may be blocked on this network); see $LogFile" }
  if ($old.Count) { Warn 'VS Code add-ons' "$(($old | ForEach-Object { "$_ $($have[$_]) (tested: $($CodeMinVersions[$_]))" }) -join ', ') - this VS Code is too old for the newer one: in VS Code, Help > Check for Updates, then run the setup again" }
  if (-not $missing.Count -and -not $old.Count) {
    $what = @(if ($added.Count) { 'added: ' + (($added | ForEach-Object { $CodeNames[$_] }) -join ', ') }; if ($updated.Count) { 'updated: ' + (($updated | ForEach-Object { $CodeNames[$_] }) -join ', ') })
    if ($what.Count) { Ok 'VS Code add-ons' "$names ready ($($what -join '; '))" } else { Ok 'VS Code add-ons' "$names already there and up to date" }
  }
}
function Install-GitDirect {
  # Second route for Git: "MinGit", the official small zip edition of Git for Windows (no installer, no admin).
  # It comes from GitHub, or from the npmmirror copy when GitHub is blocked (common in mainland China).
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { '64-bit' }
  $urls = @()
  if ($script:Blocked -notcontains 'github.com') {
    try {
      $rq = [Net.HttpWebRequest]::Create('https://github.com/git-for-windows/git/releases/latest')
      $rq.AllowAutoRedirect = $false; $rq.UserAgent = 'MetaScience-setup'; $rq.Timeout = 20000
      $rs = $rq.GetResponse(); $loc = $rs.Headers['Location']; $rs.Close()
      if ($loc -match '/tag/(v([0-9.]+)\.windows\.([0-9]+))$') {
        $v = if ($Matches[3] -eq '1') { $Matches[2] } else { "$($Matches[2]).$($Matches[3])" }
        $urls += "https://github.com/git-for-windows/git/releases/download/$($Matches[1])/MinGit-$v-$arch.zip"
      }
    } catch { Log "Git latest version lookup failed: $_" }
  }
  try {
    $list = (Invoke-WebRequest -Uri 'https://registry.npmmirror.com/-/binary/git-for-windows/' -UseBasicParsing -UserAgent 'MetaScience-setup' -TimeoutSec 30).Content | ConvertFrom-Json
    $tag = @($list | Where-Object { $_.name -match '^v[0-9]+\.[0-9]+\.[0-9]+\.windows\.[0-9]+/$' } |
             Sort-Object { [version](($_.name -replace '^v|/$', '') -replace '\.windows', '') } | Select-Object -Last 1)
    if ($tag) {
      $files = (Invoke-WebRequest -Uri $tag[0].url -UseBasicParsing -UserAgent 'MetaScience-setup' -TimeoutSec 30).Content | ConvertFrom-Json
      $f = @($files | Where-Object { $_.name -match "^MinGit-[0-9.]+-$arch\.zip$" } | Select-Object -First 1)
      if ($f) { $urls += $f[0].url }
    }
  } catch { Log "Git mirror lookup failed: $_" }
  $dest = Join-Path $env:LOCALAPPDATA 'Programs\MinGit'
  $had = Was-There $dest 'cmd\git.exe'
  $zip = Join-Path $env:TEMP 'mingit.zip'
  foreach ($u in $urls) {
    Log "MinGit from $u"
    if (-not (Download $u $zip)) { continue }
    try { Expand-Archive -LiteralPath $zip -DestinationPath $dest -Force } catch { Log "MinGit unpack failed: $_" }
    Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    $g = Join-Path $dest 'cmd\git.exe'
    if ((Test-Path -LiteralPath $g) -and -not (Signed-By $g 'Git')) { Not-Signed 'Git' $g; Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue; continue }
    if (Test-Path -LiteralPath $g) { return $true }
  }
  Record-Leftover 'core' 'dir' $dest $had
  return $false
}
function Install-NodeDirect {
  # Second route for Node.js (d-1c0491): its official zip from nodejs.org, unpacked into this account's own
  # Programs\nodejs (no admin rights). The zip must match nodejs.org's published checksum and node.exe must carry the
  # OpenJS Foundation's signature. A Programs\nodejs that is already there is never touched. Returns the folder that
  # holds node.exe, or $null. The same Node.js line (22.x) as the Mac's node_direct.
  $dest = Join-Path $env:LOCALAPPDATA 'Programs\nodejs'
  if (Test-Path -LiteralPath $dest) { Log "Node.js zip: $dest is already there; not touched"; return $null }
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
  $base = 'https://nodejs.org/dist/latest-v22.x'
  $tmp = Join-Path $env:TEMP ("ms-node-{0}" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  try {
    $sums = Join-Path $tmp 'SHASUMS256.txt'
    if (-not (Download "$base/SHASUMS256.txt" $sums)) { return $null }
    $pat = "^([0-9a-f]{64})\s+(node-v[0-9.]+-win-$arch\.zip)$"
    $line = @(Get-Content -LiteralPath $sums | Where-Object { $_ -match $pat }) | Select-Object -First 1
    if (-not ($line -and $line -match $pat)) { Log "Node.js zip: nodejs.org lists no win-$arch zip"; return $null }
    $want = $Matches[1]; $name = $Matches[2]
    $zip = Join-Path $tmp $name
    if (-not (Download "$base/$name" $zip)) { return $null }
    if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -ne $want) {
      Warn 'Node.js' 'the download does not match its published checksum, so it was not used'; return $null }
    Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
    $inner = Join-Path $tmp ($name -replace '\.zip$', '')
    $exe = Join-Path $inner 'node.exe'
    if (-not (Test-Path -LiteralPath $exe)) { Log "Node.js zip: no node.exe in $name"; return $null }
    if (-not (Signed-By $exe 'Node.js')) { Not-Signed 'Node.js' $exe; return $null }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
    Move-Item -LiteralPath $inner -Destination $dest
    return $dest
  } catch { Log "Node.js zip install failed: $_"; return $null }
  finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
function Install-UvDirect {
  # Second route for uv: its official download is a plain zip holding uv.exe. Needed because winget's
  # "portable" install fails for account names with non-English letters (seen with a Chinese name).
  # If GitHub is blocked, the same uv.exe comes from the Python package site (or its mirror).
  $bin = Join-Path $env:USERPROFILE '.local\bin'
  New-Item -ItemType Directory -Force -Path $bin | Out-Null
  $uvExes = 'uv.exe', 'uvx.exe', 'uvw.exe'
  $hadExes = @($uvExes | Where-Object { Test-Path -LiteralPath (Join-Path $bin $_) })
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64' } else { 'x86_64' }
  $tmp = Join-Path $env:TEMP ("ms-uv-{0}" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  $zip = Join-Path $tmp 'uv.zip'
  $got = $false
  if ($script:Blocked -notcontains 'github.com') {
    $got = Download "https://github.com/astral-sh/uv/releases/latest/download/uv-$arch-pc-windows-msvc.zip" $zip
  }
  if (-not $got) {
    $tag = if ($arch -eq 'aarch64') { 'win_arm64' } else { 'win_amd64' }
    foreach ($idx in @('https://pypi.org/simple', 'https://mirrors.aliyun.com/pypi/simple', 'https://pypi.tuna.tsinghua.edu.cn/simple')) {
      try {
        $page = (Invoke-WebRequest -Uri "$idx/uv/" -UseBasicParsing -UserAgent 'MetaScience-setup' -TimeoutSec 30).Content
        $links = [regex]::Matches($page, 'href="([^"]*uv-[0-9.]+-py3-none-' + $tag + '\.whl[^"]*)"')
        if (-not $links.Count) { continue }
        $best = $links | Sort-Object { [version](([regex]::Match($_.Groups[1].Value, 'uv-([0-9.]+)-py3')).Groups[1].Value) } | Select-Object -Last 1   # newest, whatever order the page lists
        $u = $best.Groups[1].Value -replace '&amp;', '&'
        $u = ([Uri]::new([Uri]"$idx/uv/", $u)).AbsoluteUri
        Log "uv wheel: $u"
        if (Download $u $zip) { $got = $true; break }
      } catch { Log "uv index $idx failed: $_" }
    }
  }
  if ($got) {
    try {
      Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
      $exes = @(Get-ChildItem -LiteralPath $tmp -Recurse -File | Where-Object { $_.Name -in 'uv.exe', 'uvx.exe', 'uvw.exe' })
      $bad = @($exes | Where-Object { -not (Signed-By $_.FullName 'uv') })
      if ($bad.Count -or -not $exes.Count) { if ($bad.Count) { Not-Signed 'uv' $bad[0].FullName } }
      else { foreach ($e in $exes) { Copy-Item -LiteralPath $e.FullName -Destination $bin -Force } }
    } catch { Log "uv unpack failed: $_" }
  }
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  Refresh-Path
  $ok = Test-Path -LiteralPath (Join-Path $bin 'uv.exe')
  # a copy that stopped part-way leaves some of the files: the ones this run put there are recorded (d-026edc d)
  if (-not $ok) { foreach ($e in $uvExes) { if ($hadExes -notcontains $e) { Record-Leftover 'core' 'file' (Join-Path $bin $e) $false } } }
  return $ok
}
# ---------- network: proxy, blocked sites, mirror sites ------------------------
# Some networks block sites (university firewalls, some countries), and some laptops have a proxy or VPN
# app configured. The setup then uses mirror sites that carry the very same files.
$script:Cran = 'https://cloud.r-project.org'
$script:Blocked = @(); $script:DeadProxy = $null
function Test-Site($url, $t = 12) {
  try { Invoke-WebRequest -Uri $url -Method Head -UseBasicParsing -TimeoutSec $t -UserAgent 'MetaScience-setup' | Out-Null; return $true }
  catch { return [bool]$_.Exception.Response }    # an HTTP error still proves the site is reachable
}
# A proxy address without its login, for the screen and the log (the AI helper is given the log); the programs get the
# whole address.
function Proxy-Shown($p) { return ("$p" -replace '(^|://)[^/\s]*@', '$1') }
function Setup-Proxy {
  $is = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
  if ($is.AutoConfigURL) { Log "proxy auto-config script set: $(Proxy-Shown $is.AutoConfigURL)" }
  # A proxy can come from two places, and they reach different programs: an HTTPS_PROXY/HTTP_PROXY variable of the
  # account is followed by OpenCode, uv, npm and git but ignored by PowerShell's own downloads (so the site check below
  # passes), the Windows setting the other way round. Production 2026-11-30: HTTPS_PROXY pointed at a VPN app that was
  # not running; every site "reachable", yet OpenCode got ECONNREFUSED on every try.
  $proxy = $env:HTTPS_PROXY; $var = 'HTTPS_PROXY'
  if (-not $proxy) { $proxy = $env:HTTP_PROXY; $var = 'HTTP_PROXY' }
  if (-not $proxy -and $is.ProxyEnable -eq 1 -and $is.ProxyServer) {
    $var = $null
    $proxy = [string]$is.ProxyServer
    if ($proxy -match 'https=([^;]+)') { $proxy = $Matches[1] } elseif ($proxy -match '(^|;)http=([^;]+)') { $proxy = $Matches[2] }
  }
  if (-not $proxy) { return }
  if ($proxy -notmatch '^[a-zA-Z]+://') { $proxy = "http://$proxy" }
  $shown = Proxy-Shown $proxy
  Log "proxy: $shown"
  $open = $false
  try { $u = [Uri]$proxy; $c = New-Object Net.Sockets.TcpClient; $ar = $c.BeginConnect($u.Host, $u.Port, $null, $null)
        $open = $ar.AsyncWaitHandle.WaitOne(4000) -and $c.Connected; $c.Close() } catch {}
  if (-not $open) {
    $script:DeadProxy = $shown
    if ($var) {
      Warn 'Proxy' "the setting $var of this account sends internet traffic through $shown, but nothing answers there; OpenCode follows it and cannot reach the AI."
      Say  '        If you use a VPN or proxy app (for example Clash or v2rayN), start it. If you do not, remove the setting:'
      Say  "        Start menu > type ""environment variables"" > Edit environment variables for your account > $var > Delete > OK."
      Say  '        Then close this window and run the setup again.'
    } else {
      Warn 'Proxy' "Windows is set to send internet traffic through $shown, but nothing answers there."
      Say  '        If you use a VPN or proxy app (for example Clash or v2rayN), start it. If you do not,'
      Say  '        open Settings > Network & internet > Proxy and switch off "Use a proxy server". Then run this again.'
    }
    return
  }
  foreach ($n in 'HTTP_PROXY', 'HTTPS_PROXY') { if (-not [Environment]::GetEnvironmentVariable($n)) { Set-Item "env:$n" $proxy } }
  if (-not $env:NO_PROXY) { $env:NO_PROXY = 'localhost,127.0.0.1' }
  if ($var) { Ok 'Proxy' "downloads go through the proxy in this account's $var setting ($shown)" }
  else { Ok 'Proxy' "downloads go through the proxy set in Windows ($shown)" }
}
function Setup-Network {
  # what each site is needed for; a blocked site is replaced by a mirror where one exists
  $sites = [ordered]@{
    'github.com'          = 'OpenCode, Git, Python; Quarto then comes from inside RStudio'
    'opencode.ai'         = 'the free AI models'
    'cloud.r-project.org' = 'R and R packages'
    'pypi.org'            = 'Python packages'
    'registry.npmjs.org'  = 'OpenCode (second source)'
    'cdn.winget.microsoft.com' = 'the Windows package installer (winget)'
  }
  $script:Blocked = @($sites.Keys | Where-Object { -not (Test-Site "https://$_") })
  if ($script:Blocked.Count -eq $sites.Count) {
    Fail 'Internet access' 'no download site can be reached'
    if ($script:DeadProxy) { Say "        Most likely cause: the proxy setting above ($($script:DeadProxy)). Start the VPN app or switch the proxy off, then run this again."; return $false }
    Say  '        Check that Wi-Fi is connected and that a browser can open https://github.com .'
    Say  '        University or hotel Wi-Fi may first need a login page in the browser. A VPN or proxy app can also block traffic.'
    return $false
  }
  if (-not $script:Blocked.Count) { Ok 'Internet access' 'all download sites reachable'; return $true }
  foreach ($b in $script:Blocked) { Warn 'Blocked site' "$b cannot be reached from this network (needed for $($sites[$b]))" }
  if ($script:Blocked -contains 'github.com' -and (Test-Site 'https://registry.npmmirror.com')) {
    $env:UV_PYTHON_INSTALL_MIRROR = 'https://registry.npmmirror.com/-/binary/python-build-standalone'
    Say '        Python will be downloaded from a mirror site instead of GitHub.'
  }
  if ($script:Blocked -contains 'pypi.org') {
    foreach ($m in 'https://mirrors.aliyun.com/pypi/simple', 'https://pypi.tuna.tsinghua.edu.cn/simple') {
      if (Test-Site "$m/") { $env:UV_DEFAULT_INDEX = $m; Say "        Python packages will come from the mirror $m"; break }
    }
  }
  if ($script:Blocked -contains 'cloud.r-project.org') {
    foreach ($m in 'https://cran.wu.ac.at', 'https://mirrors.tuna.tsinghua.edu.cn/CRAN', 'https://cran.ms.unimelb.edu.au') {
      if (Test-Site "$m/") { $script:Cran = $m; Say "        R packages will come from the mirror $m"; break }
    }
  }
  Say '        If something below fails, connect to a different network (e.g. a phone hotspot) or turn on your VPN, and run this again.'
  return $true
}

function Get-SacState {
  # Smart App Control: 'On' blocks program files (.exe/.dll/.pyd) that Microsoft's cloud does not know, file by
  # file. Measured 2026-11-09 on a Windows 11 test computer: with it On, every tool installs, but it blocks single
  # files inside R and Python packages (R tzdb.dll -> readr; a pandas .pyd), so course work fails at random.
  # Neither we nor the package authors can sign those files. 'Eval' (evaluation) only watches and blocks nothing.
  $s = $null
  try { $s = [string](Get-MpComputerStatus -ErrorAction Stop).SmartAppControlState } catch {}
  if (-not $s) {
    $v = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction SilentlyContinue).VerifiedAndReputablePolicyState
    $s = switch ($v) { 0 { 'Off' } 1 { 'On' } 2 { 'Eval' } default { '' } }
  }
  return $s
}
function Check-SmartAppControl {
  $s = Get-SacState
  if ($s -ne 'On') {
    if ($s -eq 'Eval') { Ok 'Smart App Control' 'evaluation mode (blocks nothing)' }
    elseif ($s -eq 'Off') { Ok 'Smart App Control' 'off' }
    return
  }
  Warn 'Smart App Control' 'is ON. It will block parts of R and Python that the course needs.'
  Say ''
  Say '  Smart App Control is a Windows protection that blocks any program file Microsoft does not yet know.'
  Say '  The course tools install, but it then blocks single files inside the R and Python packages, so your'
  Say '  analyses fail at random. Your normal virus protection (Microsoft Defender) stays on either way.'
  Say ''
  Say '  To use this computer for the course, switch Smart App Control off (your choice):'
  Say '    1. Windows Security opens now (or: Start > Windows Security > App & browser control).'
  Say '    2. Click "Smart App Control settings", choose "Off", and confirm.'
  Say '    Note: Windows may not let you switch it back on later without resetting Windows.'
  Say '  If you prefer not to, stop here and ask your teacher about the browser-only option (GitHub Codespaces).'
  if ($Yes -or $DryRun) { return }
  Start-Process 'windowsdefender://appbrowser' -ErrorAction SilentlyContinue
  while ((Get-SacState) -eq 'On') {
    $a = Read-Host '  When it shows Off, press Enter. To stop the setup, type Q. To continue anyway, type C'
    if ($a -match '^\s*(q|quit|stop|cancel)\s*$') { Say '  Setup stopped. Nothing was installed.'; Send-Result 'stopped'; exit 2 }
    # the whole word: "Cancel" once counted as "continue"
    if ($a -match '^\s*(c|continue)\s*$') { Warn 'Smart App Control' 'still ON: expect the Python and R checks to fail'; return }
  }
  Ok 'Smart App Control' 'now off'
}
function Precheck {
  Step '1/9  Checking this computer'
  # test hook: a stop in step 1 must still reach the offer to send the report (tests\exit-paths.ps1)
  if ($env:MS_TEST_FAIL_AT -eq 'precheck') { Fail 'Test stop' 'MS_TEST_FAIL_AT=precheck'; return $false }
  $os = Get-CimInstance Win32_OperatingSystem
  $arch = $env:PROCESSOR_ARCHITECTURE
  Ok 'System' "$($os.Caption) build $($os.BuildNumber), $arch"
  if ([int]$os.BuildNumber -lt 17763) { Fail 'Windows version' 'Windows 10 version 1809 or newer is needed'; return $false }
  Check-SmartAppControl
  $drive = (Get-Item -LiteralPath $env:USERPROFILE).PSDrive
  $freeGb = [math]::Floor((Get-PSDrive $drive.Name).Free / 1GB)
  # The chosen parts that are not here yet, plus 2 GB for the downloads while installing; 3 GB more leaves room
  # for course work. Before 2026-11-12 this was a flat 8 GB for every computer.
  $needGb = Estimate-Gb; $minGb = [math]::Ceiling($needGb + 2)
  if ($freeGb -lt $minGb) { Fail 'Free disk space' "$freeGb GB free; this setup needs about $needGb GB, plus 2 GB while it installs. Free up space (or install fewer parts: install-windows.cmd -Choose), then run it again"; return $false }
  elseif ($freeGb -lt $minGb + 3) { Warn 'Free disk space' "$freeGb GB free; the setup will use about $needGb GB, which leaves little room for your course work" }
  elseif ($needGb -lt 0.1) { Ok 'Free disk space' "$freeGb GB free; what you chose is already on this computer" }
  else { Ok 'Free disk space' "$freeGb GB free; this setup will use about $needGb GB" }
  Setup-Proxy
  if (-not (Setup-Network)) { return $false }
  if (-not (Have 'winget')) {
    # winget is often installed but its folder is missing from PATH in some windows: add it
    $wa = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    if (Test-Path -LiteralPath (Join-Path $wa 'winget.exe')) { $env:Path = "$env:Path;$wa" }
  }
  if (-not (Have 'winget')) {
    Fail 'winget' 'the Windows package installer is missing: install "App Installer" from Microsoft Store, then run this again'
    if (-not $DryRun) { Start-Process 'ms-windows-store://pdp/?productid=9NBLGGH4NNS1' -ErrorAction SilentlyContinue }
    return $false
  }
  Ok 'winget' ((& winget --version) -join '')
  return $true
}

function Find-Tool($t) {
  # Looks for a tool on PATH and in the standard install folders, for ANY account on this computer
  # (machine-wide in Program Files, or per-user in this account). Returns the folder to put on PATH, or $null.
  # VS Code: a "code" on PATH can be another editor built from VS Code (Cursor and others; production 2026-11-19, a Mac):
  # it counts only when it is VS Code's own, else VS Code's standard folders are looked in
  if ($t.cmd -and (Have $t.cmd)) {
    $pd = Split-Path -Parent (Get-Command $t.cmd).Source
    if ($t.name -eq 'VS Code') { if (Is-VSCodeCli (Join-Path $pd 'code.cmd')) { return $pd } }
    elseif (Is-Tool $t.cmd) { return $pd }   # another program with the same name: look in the tool's own folders
  }
  $roots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs')) | Where-Object { $_ }
  foreach ($root in $roots) {
    foreach ($rel in $t.dirs) {
      foreach ($d in @(Get-Item -Path (Join-Path $root $rel) -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName $t.exe)) { return $d.FullName }
      }
    }
  }
  # winget "portable" packages (uv, Node.js for one account) are unpacked under WinGet\Packages\<id>_...; winget
  # then links them into WinGet\Links, which fails for account names with non-English letters (e.g. "Jürgen").
  # The program itself is there and works, so use its own folder.
  if ($t.id) {
    $wp = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    foreach ($pkg in @(Get-ChildItem -LiteralPath $wp -Directory -Filter "$($t.id)_*" -ErrorAction SilentlyContinue)) {
      $hit = @(Get-ChildItem -LiteralPath $pkg.FullName -Recurse -Depth 2 -File -Filter $t.exe -ErrorAction SilentlyContinue) | Select-Object -First 1
      if ($hit) { return $hit.DirectoryName }
    }
  }
  if ($t.name -eq 'R') {   # R also records its location in the registry
    foreach ($k in 'HKLM:\SOFTWARE\R-core\R', 'HKCU:\SOFTWARE\R-core\R') {
      $p = (Get-ItemProperty -Path $k -ErrorAction SilentlyContinue).InstallPath
      if ($p -and (Test-Path -LiteralPath (Join-Path $p 'bin\Rscript.exe'))) { return (Join-Path $p 'bin') }
    }
  }
  return $null
}

# ---------- R older than 4.5 (d-872f0e) ------------------------------------------------
# The course packages no longer come ready-built for R older than 4.5, so all of them fail there (class
# 2026-11-09, a Mac with R 4.0.0). winget --no-upgrade rightly keeps an old R, so the current R is installed NEXT
# to it, for this account only (CRAN's installer, /CURRENTUSER: no admin; tested 2026-11-12 with R 4.6.2), and put
# first on this account's PATH. The old R stays.
$RMin = [version]'4.5'
function R-Version($bin) {   # the version of the R in this bin folder: from its folder name (R-4.6.2), else by asking it
  $n = Split-Path -Leaf (Split-Path -Parent $bin)
  if ($n -match '^R-(\d+\.\d+\.\d+)') { return [version]$Matches[1] }
  try { $v = "$((& (Join-Path $bin 'Rscript.exe') -e 'cat(as.character(getRversion()))') 2>$null)".Trim(); if ($v) { return [version]$v } } catch { Log "R version of $bin unknown: $_" }
  return $null
}
function Find-CurrentR {   # the bin folder of the newest R 4.5 or newer on this computer, or $null
  $c = @()
  if (Have 'Rscript') { $c += Split-Path -Parent (Get-Command Rscript).Source }
  foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs')) | Where-Object { $_ }) {
    $c += @(Get-Item -Path (Join-Path $root 'R\R-*\bin') -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  }
  foreach ($k in 'HKCU:\SOFTWARE\R-core\R', 'HKLM:\SOFTWARE\R-core\R') {   # an R in a folder of its own choosing
    $ip = (Get-ItemProperty -Path $k -ErrorAction SilentlyContinue).InstallPath; if ($ip) { $c += Join-Path $ip 'bin' }
  }
  $best = $null; $bv = $null
  foreach ($b in @($c | Select-Object -Unique)) {
    if (-not (Test-Path -LiteralPath (Join-Path $b 'Rscript.exe'))) { continue }
    $v = R-Version $b
    if ($v -and $v -ge $RMin -and (-not $bv -or $v -gt $bv)) { $best = $b; $bv = $v }
  }
  return $best
}
function Plain-Path($dir) {   # $dir, or Windows' short (8.3) name for it when its name has non-English letters; $null if none
  if ("$dir" -notmatch '[^\x00-\x7F]') { return $dir }
  try { $s = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($dir).ShortPath } catch { $s = $null }
  if ($s -and $s -notmatch '[^\x00-\x7F]') { return $s }
  return $null
}
function Own-PlainHome($part) {
  # This account's own folder with plain letters only: ProgramData\metascience-<id> (<id> from the account's SID), for
  # what cannot live under a profile folder with non-English letters (Quarto's alias, R's packages). Readable and
  # changeable only by this account, SYSTEM and Administrators, so no other account can change what is in it.
  # $null when ProgramData's name is not plain, or the folder belongs to another account.
  $pd = $env:ProgramData
  if (-not $pd -or $pd -match '[^\x00-\x7F]') { return $null }
  try {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $sha = New-Object Security.Cryptography.SHA256Managed
    $h = (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($sid)) | Select-Object -First 4 | ForEach-Object { $_.ToString('x2') }) -join '')
    $home2 = Join-Path $pd "metascience-$h"
    # the closed list, built first: the whole list is replaced, nothing inherited from ProgramData (where every account
    # may add), no other rule kept
    $own = New-Object Security.AccessControl.DirectorySecurity
    $own.SetAccessRuleProtection($true, $false)
    foreach ($who in $sid, 'S-1-5-18', 'S-1-5-32-544') {
      $own.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier $who),
        'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    }
    $made = -not (Test-Path -LiteralPath $home2)
    # born with that list: made first and closed afterwards, the folder would inherit ProgramData's "every account may
    # add files and folders" for a moment, long enough for another account to plant an R folder in it (review 2026-12-10)
    if ($made) { (New-Object IO.DirectoryInfo $home2).Create($own) }
    $acl = Get-Acl -LiteralPath $home2
    if ($acl.Owner -ne [Security.Principal.WindowsIdentity]::GetCurrent().Name) {
      Log "plain-letter folder: $home2 belongs to $($acl.Owner), not this account; not used"; return $null
    }
    (Get-Item -LiteralPath $home2 -Force).SetAccessControl($own)
    if ($made) { Record-Install $part 'pathdir' $home2 }
    return $home2
  } catch { Log "plain-letter folder failed: $($_.Exception.Message)"; return $null }
}
function Plain-Alias($dir) {
  # A plain-letter alias (a junction) for $dir, for when Windows keeps no short name for it (d-5f0323; short names can
  # be switched off per drive). Measured 2026-12-10: Quarto started from a folder with non-English letters fails
  # ("Error running Lua"), the same Quarto started through a plain-letter junction to that folder makes the report.
  # The junction sits in a folder of this account under ProgramData (plain letters on every Windows), readable and
  # changeable only by this account, Windows and administrators, so no other account can point it elsewhere.
  # Returns the alias, or $null when none can be made; the uninstall removes the junction, never what it points at.
  if (-not (Test-Path -LiteralPath $dir)) { return $null }
  $home2 = Own-PlainHome 'quarto'
  if (-not $home2) { return $null }
  try {
    $link = Join-Path $home2 'quarto'
    $it = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
    if ($it -and -not ($it.Attributes -band [IO.FileAttributes]::ReparsePoint)) { Log "plain-letter alias: $link is a real folder; not used"; return $null }
    if ($it -and "$(@($it.Target)[0])".TrimEnd('\') -ne "$dir".TrimEnd('\')) { [IO.Directory]::Delete($link); $it = $null }
    if (-not $it) { New-Item -ItemType Junction -Path $link -Value $dir -ErrorAction Stop | Out-Null; Log "plain-letter alias: $link -> $dir" }
    Record-Install 'quarto' 'dir' $link
    return $link
  } catch { Log "plain-letter alias for $dir failed: $($_.Exception.Message)"; return $null }
}
function Use-QuartoPlainPath {
  # Quarto cannot make reports from a folder whose name has letters outside English, such as a Quarto installed for
  # an account with a Chinese name (production report 2026-11-30, d-428c3c: render failed with no message; open
  # upstream as quarto-dev/quarto-cli#993): its Lua filters lose those letters and cannot find Quarto's own files.
  # Started through Windows' short name for the same folder (plain letters only), it works; so PATH gets that name.
  if (-not (Has-Part 'quarto') -or $DryRun -or -not (Have 'quarto')) { return }
  $bin = Split-Path -Parent (Get-Command quarto).Source
  if ($bin -notmatch '[^\x00-\x7F]') { return }
  $plain = Plain-Path $bin
  if (-not $plain) {   # no short name: a plain-letter alias for Quarto's folder (bin's parent: Quarto finds its own files from there)
    $alias = Plain-Alias (Split-Path -Parent $bin)
    if ($alias) { $plain = Join-Path $alias (Split-Path -Leaf $bin) }
  }
  if (-not $plain) {
    Warn 'Quarto' 'its folder name has non-English letters, where Quarto cannot make reports, and Windows keeps no short name for it; reports may fail'
    return
  }
  $key = $bin.TrimEnd('\').ToLowerInvariant()
  $pathParts = @(Split-PathList (Get-UserPathRaw))
  $rest = @($pathParts | Where-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLowerInvariant() -ne $key })
  # the setup's own PATH entry for it is replaced; an entry the student made stays (the uninstall could not put it
  # back), and the short name goes in front of it so that it is the one found
  $f = Join-Path $StateDir 'installed.tsv'
  $ours = (Test-Path -LiteralPath $f) -and @(Get-Content -LiteralPath $f -Encoding UTF8 | Where-Object {
    $c = $_ -split "`t"; $c.Count -ge 3 -and $c[1] -eq 'path' -and $c[2].TrimEnd('\').ToLowerInvariant() -eq $key }).Count
  if ($ours) {
    if ($rest.Count -ne $pathParts.Count) { Set-UserPathRaw ($rest -join ';'); Log "took off user PATH (non-English letters): $bin" }
    $env:Path = (@($env:Path.Split(';') | Where-Object { $_ -and $_.TrimEnd('\').ToLowerInvariant() -ne $key }) -join ';')
    Add-UserPath $plain 'quarto'
  } else {
    $pk = $plain.TrimEnd('\').ToLowerInvariant()
    $others = @($pathParts | Where-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLowerInvariant() -ne $pk })
    Set-UserPathRaw ((@($plain) + $others) -join ';'); Log "put in front on user PATH: $plain (the student's own Quarto entry stays)"
    Record-Install 'quarto' 'path' $plain
    $env:Path = "$plain;" + (@($env:Path.Split(';') | Where-Object { $_ -and $_.TrimEnd('\').ToLowerInvariant() -ne $pk }) -join ';')
  }
  Say "  Quarto's folder name has non-English letters, which Quarto cannot work from; it now starts through Windows' short name for that folder ($plain)"
}
function Use-PlainTemp {
  # Quarto cannot make reports when the temporary folder's name has letters outside English either (measured
  # 2026-12-04 with a profile named with accented letters: Pandoc reads Quarto's temporary files through a garbled
  # name, "recoverEncode ... '\65533'"; d-428c3c). Windows keeps that folder inside the account's own folder, so an
  # account name with such letters gives one. The same folder by its short name works, so this account's TEMP and TMP
  # get that name: nothing moves, and the uninstall puts the old setting back.
  if ($DryRun -or -not ((Has-Part 'quarto') -or (Has-Part 'r'))) { return }
  $part = if (Has-Part 'quarto') { 'quarto' } else { 'r' }
  $set = @(); $warned = $false
  foreach ($v in 'TEMP', 'TMP') {
    $raw = Get-UserEnvRaw $v
    $dir = [Environment]::ExpandEnvironmentVariables($raw)
    if (-not $raw -or $dir -notmatch '[^\x00-\x7F]' -or -not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
    $plain = Plain-Path $dir
    if (-not $plain) {
      if (-not $warned) { Warn 'Quarto' "the temporary folder's name has non-English letters, where Quarto cannot make reports, and Windows keeps no short name for it; reports may fail ($dir)" }
      $warned = $true; continue
    }
    Record-Install $part 'env' "$v=$raw"
    Set-UserEnvRaw $v $plain; Set-Item -Path "Env:\$v" -Value $plain
    Log "set this account's $v from $raw to $plain"; $set += $v
  }
  if ($set.Count) { Say "  The temporary folder's name has non-English letters, which Quarto cannot work with; $($set -join ' and ') now name it by Windows' short name for the same folder" }
}
function Plain-Arg($p) {   # a path for programs that lose non-English letters in their arguments (Windows' tar.exe, d-428c3c)
  if ("$p" -notmatch '[^\x00-\x7F]') { return $p }
  if (Test-Path -LiteralPath $p -PathType Container) { $s = Plain-Path $p }
  else {
    # an existing file: Windows' short name of the whole path, its own name too (d-24b2a8); a file not made yet: its
    # folder's short name, then the name as it is
    $s = $null
    if (Test-Path -LiteralPath $p -PathType Leaf) { try { $s = (New-Object -ComObject Scripting.FileSystemObject).GetFile($p).ShortPath } catch { $s = $null } }
    if (-not $s -or $s -match '[^\x00-\x7F]') { $d = Plain-Path (Split-Path -Parent $p); $s = if ($d) { Join-Path $d (Split-Path -Leaf $p) } else { $null } }
  }
  if ($s -and $s -notmatch '[^\x00-\x7F]') { return $s }
  return $p
}
function Put-PathFirst($dir) {   # this folder first on this account's PATH and in this window (an older R further down stays)
  $pathParts = @(Split-PathList (Get-UserPathRaw))
  $key = $dir.TrimEnd('\').ToLowerInvariant()
  $norm = @($pathParts | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLowerInvariant() })
  if (-not $norm.Count -or $norm[0] -ne $key) {
    if ($DryRun) { Say "  [dry-run] put $dir first on your PATH" }
    else {
      $rest = @(); for ($i = 0; $i -lt $pathParts.Count; $i++) { if ($norm[$i] -ne $key) { $rest += $pathParts[$i] } }
      Set-UserPathRaw ((@($dir) + $rest) -join ';'); Log "put first on user PATH: $dir"
      if ($norm -notcontains $key) { Record-Install 'core' 'path' $dir }
    }
  }
  $env:Path = (@($dir) + @($env:Path.Split(';') | Where-Object { $_ -and $_.TrimEnd('\').ToLowerInvariant() -ne $key })) -join ';'
  $m = @(([Environment]::GetEnvironmentVariable('Path', 'Machine')).Split(';') | Where-Object { $_ -and (Test-Path -LiteralPath (Join-Path $_ 'Rscript.exe')) })
  if ($m.Count) { Warn 'R on PATH' "the computer-wide PATH lists another R first ($($m[0])); new windows may start that one. In RStudio, choose R under Tools > Global Options > General." }
}
function Install-RDirect {   # the current R from CRAN, for this account only; returns its folder, or $null
  $name = $null
  try {   # CRAN's release page points to the current installer, e.g. R-4.6.2-win.exe
    $page = (Invoke-WebRequest -Uri "$($script:Cran)/bin/windows/base/release.html" -UseBasicParsing -UserAgent 'MetaScience-setup' -TimeoutSec 30).Content
    if ($page -match 'URL=(R-[0-9.]+-win\.exe)') { $name = $Matches[1] }
  } catch { Log "R version lookup failed: $_" }
  if (-not $name) { $name = 'R-4.6.2-win.exe' }   # fallback if the page cannot be read
  $exe = Join-Path $env:TEMP $name
  Say "  Downloading $($name -replace '-win\.exe$','') for this account only (about 90 MB)..."
  if (-not (Download "$($script:Cran)/bin/windows/base/$name" $exe)) { return $null }
  if (-not (Signed-By $exe 'R')) { Not-Signed 'R' $exe; return $null }
  $dir = Join-Path $env:LOCALAPPDATA ("Programs\R\" + ($name -replace '-win\.exe$', ''))
  $had = Was-There $dir 'bin\Rscript.exe'
  $code = Run-Native $exe @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CURRENTUSER', '/NOICONS', "/DIR=`"$dir`"") 1800
  Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
  if ($code -eq 0 -and (Test-Path -LiteralPath (Join-Path $dir 'bin\Rscript.exe'))) { return $dir }
  Log "R installer exit $code"; Record-Leftover 'r' 'inno' $dir $had; return $null
}

# ---------- parts the student chooses (owner request 2026-11-12) ---------------------
# The AI assistant (OpenCode), Git and uv (which runs the setup's own Python helper) are always installed.
$AllParts = @('r', 'rstudio', 'quarto', 'python', 'node', 'vscode', 'web', 'codex', 'claude', 'articles', 'vibe', 'consult')
$MenuParts = @('r', 'rstudio', 'quarto', 'python', 'node', 'vscode')   # the numbered list; Enter = all of these
# Owner request 2026-11-16: these three are each explained and asked on their own, and only a typed yes or no counts
# (Enter alone does not). Recommended answers: web yes; codex and claude no (they need a ChatGPT or Claude plan).
# article-finder (added 2026-12-19, recommended yes) is asked the same way; a student who answered the first three
# with an older setup is asked only this one, once (never by an update). Mistral Vibe (added 2026-12-23, recommended no:
# a backup for students whose free AI runs out) is asked the same way, and is never part of an unattended run.
# consult (added 2026-12-24, recommended no: opt-in) is asked the same way, and is never part of an unattended run.
$AskParts = @('web', 'codex', 'claude', 'articles', 'vibe', 'consult')
$DefaultParts = @('r', 'rstudio', 'quarto', 'python', 'node', 'vscode', 'web', 'articles')   # unattended runs (-Yes)
# The parts of a setup from before the student could choose (no parts.txt). An update never adds a part the student
# did not choose: VS Code and the three extras (added 2026-11-16) come only when they run the setup themselves.
$LegacyParts = @('r', 'rstudio', 'quarto', 'python', 'node')
$GuiParts = @('rstudio', 'vscode')   # desktop programs: left out with -NoGui
# gb: installed size, measured on one Windows 11 computer on 2026-11-12 (not yet on a fresh computer);
# web, codex and claude measured 2026-11-16 (npm installs into an empty folder: 462, 492 and 356 MB; GitHub CLI ~50 MB)
$PartInfo = @{
  # Measured on a fresh Windows 11 VM, 2026-12-04 (tests/vm/real-install.ps1): R 0.19 + all course packages 0.20, RStudio 1.45, Quarto 0.46, Python 0.94 (uv's Python and cache 0.47 + the course folder 0.47),
  # Node.js 0.09, VS Code 1.23 with its add-ons and settings. Rounded up: the free-space check relies on these.
  r       = @{ name = 'R and the course R packages';              gb = 0.4 }
  rstudio = @{ name = 'RStudio (an editor for R; needs R)';       gb = 1.5 }
  quarto  = @{ name = 'Quarto (turns an analysis into a report)'; gb = 0.5 }
  python  = @{ name = 'Python course packages';                   gb = 1.0 }
  node    = @{ name = 'Node.js (a few optional AI tools need it)'; gb = 0.1 }
  vscode  = @{ name = 'VS Code (code editor; OpenCode, Python and R add-ons)'; gb = 1.3 }
  web     = @{ name = 'Website tools (GitHub CLI, Vercel, Neon, Railway)'; gb = 0.5 }
  codex   = @{ name = 'Codex (OpenAI; for a ChatGPT plan)';       gb = 0.5 }
  claude  = @{ name = 'Claude Code (Anthropic; for a paid Claude plan)'; gb = 0.4 }
  articles = @{ name = 'article-finder (an AI skill: finds open-access papers)'; gb = 0.1 }   # 1 MB, and its PDF reader via uv
  vibe     = @{ name = 'Mistral Vibe (a backup AI assistant with its own free allowance)'; gb = 0.4 }   # 322 MB, measured 2026-12-23
  consult  = @{ name = 'consult (an AI skill: a second opinion from another AI model)'; gb = 0.1 }   # 2 MB; it runs on uv's Python
}
# Pinned versions (checked 2026-11-16), installed with npm into a folder of their own per part; the GitHub CLI comes
# as its official zip. A tool already on this computer is used as it is (never upgraded).
$WebTools = @(
  @{ pkg = 'vercel@65.16.0';       cmd = 'vercel';  name = 'Vercel CLI (websites)' },
  @{ pkg = 'neonctl@9.5.1';        cmd = 'neonctl'; name = 'Neon CLI (databases)' },
  @{ pkg = '@railway/cli@5.74.1';  cmd = 'railway'; name = 'Railway CLI (small servers)'; github = $true }   # its installer downloads from GitHub
)
$GhVersion = '2.104.0'
# Mistral Vibe comes from PyPI with uv, into uv's own tools folder. The date keeps the packages it needs at what was there
# that day (3.2.7 is from 2026-12-18). A Python mirror may not know upload dates: then only the version is pinned.
$VibePkg = 'mistral-vibe==3.2.7'; $VibeCutoff = '2026-12-20'
$CodexPkg  = '@openai/codex@0.169.0'
$ClaudePkg = '@anthropic-ai/claude-code@2.1.325'
$script:Parts = $DefaultParts
function Has-Part($p) { $script:Parts -contains $p }
function Tool-Defs {
  @(
    @{ id = 'Git.Git';           name = 'Git';     part = 'core';    cmd = 'git';     exe = 'git.exe';     dirs = @('Git\cmd', 'MinGit\cmd') },
    @{ id = 'OpenJS.NodeJS.LTS'; name = 'Node.js'; part = 'node';    cmd = 'node';    exe = 'node.exe';    dirs = @('nodejs') },
    @{ id = 'astral-sh.uv';      name = 'uv';      part = 'core';    cmd = 'uv';      exe = 'uv.exe';      dirs = @() },
    @{ id = 'RProject.R';        name = 'R';       part = 'r';       cmd = 'Rscript'; exe = 'Rscript.exe'; dirs = @('R\R-*\bin') },
    @{ id = 'Posit.RStudio';     name = 'RStudio'; part = 'rstudio'; cmd = '';        exe = 'rstudio.exe'; dirs = @('RStudio') },
    # after RStudio: without GitHub, Quarto can come from the RStudio installed just before (d-e4a52e)
    @{ id = 'Posit.Quarto';      name = 'Quarto';  part = 'quarto';  cmd = 'quarto';  exe = 'quarto.exe';  dirs = @('Quarto\bin') },
    @{ id = 'Microsoft.VisualStudioCode'; name = 'VS Code'; part = 'vscode'; cmd = 'code'; exe = 'code.cmd'; dirs = @('Microsoft VS Code\bin') }
  )
}
function Tool-Def($name) { Tool-Defs | Where-Object { $_.name -eq $name } | Select-Object -First 1 }
function Part-Gb($p) {   # what a part still needs on this computer: 0 when it is already there
  switch ($p) {
    'r'       { if (Find-CurrentR) { return 0.2 } }          # the course R packages may still be missing; an R older than 4.5 gets a new one
    'rstudio' { if (Find-Tool (Tool-Def 'RStudio')) { return 0 } }
    'quarto'  { if (Find-Tool (Tool-Def 'Quarto')) { return 0 } }
    'node'    { if (Find-Tool (Tool-Def 'Node.js')) { return 0 } }
    'python'  { if (Test-Path -LiteralPath (Join-Path $CourseDir '.venv')) { return 0 } }
    'vscode'  { if (Find-Tool (Tool-Def 'VS Code')) { return 0.2 } }   # VS Code is here; its add-ons may still be missing
    'web'     { if ((Is-Tool 'gh') -and -not @($WebTools | Where-Object { -not (Is-Tool $_.cmd) }).Count) { return 0 } }   # by their answer (d-d6c02f)
    'codex'   { if (Is-Tool 'codex') { return 0 } }
    'claude'  { if (Is-Tool 'claude') { return 0 } }
    'vibe'    { if (Is-Tool 'vibe') { return 0 } }
    'articles' { if (@(AF-Dirs | Where-Object { Test-Path -LiteralPath (Join-Path $_ '.article-finder-install') }).Count) { return 0 } }
    'consult'  { if (@(Consult-Dirs | Where-Object { Test-Path -LiteralPath (Join-Path $_ '.consult-install') }).Count) { return 0 } }
  }
  return $PartInfo[$p].gb
}
function Estimate-Gb {   # disk space this run will use: only the chosen parts that are not on this computer yet
  $gb = 0.0
  if (-not (Have 'opencode')) { $gb += 0.6 }                          # OpenCode: command line + desktop app
  if (-not (Find-Tool (Tool-Def 'Git'))) { $gb += 0.4 }
  if (-not (Find-Tool (Tool-Def 'uv'))) { $gb += 0.2 }                # uv and its Python
  foreach ($p in $script:Parts) { $gb += (Part-Gb $p) }
  return [math]::Round($gb, 1)
}
function Parse-Parts([string]$text) {
  $want = @(); $bad = @()
  foreach ($w in @("$text" -split '[,;\s]+' | Where-Object { $_ })) {
    $w = $w.ToLowerInvariant()
    if ($w -eq 'all') { $want += $AllParts } elseif ($w -eq 'none') { } elseif ($AllParts -contains $w) { $want += $w } else { $bad += $w }
  }
  if ($want -contains 'rstudio' -and $want -notcontains 'r') { $want += 'r' }   # RStudio does not work without R
  # the website tools, Codex and Claude Code are installed with npm, which comes with Node.js
  if (@($want | Where-Object { $_ -in 'web', 'codex', 'claude' }).Count -and $want -notcontains 'node') { $want += 'node' }
  return @{ want = @($AllParts | Where-Object { $want -contains $_ }); bad = $bad }
}
function Ask-YesNo($prompt) {   # only a typed yes or no counts; Enter alone asks again (owner request 2026-11-16)
  for ($try = 0; $try -lt 3; $try++) {
    $a = "$(Read-Host "$prompt Type yes or no")".Trim().ToLowerInvariant()
    if ($a -in 'y', 'yes') { return $true }
    if ($a -in 'n', 'no') { return $false }
    Say '  Please type yes or no (pressing Enter alone does not choose).'
  }
  Say '  No answer, so it is not installed. To choose again later: install-windows.cmd -Choose'
  return $false
}
function Ask-Extras([string[]]$only = $AskParts) {   # the optional extras, each explained and answered with a typed yes or no
  $want = @()
  if ($only -contains 'web') {
  Say ''
  Say '--- Optional: publishing your tools as websites  (recommended: yes; about 0.5 GB) ---'
  Say '  Installs four free command-line tools that the AI assistant can use for you:'
  Say '    GitHub CLI (gh) - keeps your code on GitHub     Vercel - puts your tool online as a website'
  Say '    Neon - a database for it                        Railway - a small server, if your tool needs one'
  Say '  Each needs its own free account, which you create only when you want to publish something.'
  Say '  Their free plans need no payment card: never enter a card on any of these sites.'
  if (Ask-YesNo '  Install the website tools?') { $want += 'web' }
  }
  if ($only -contains 'codex') {
  Say ''
  Say '--- Optional: Codex, the AI assistant from OpenAI  (recommended: no, unless you have ChatGPT; about 0.5 GB) ---'
  Say '  Codex signs in with your ChatGPT account and uses that plan''s AI, which is stronger than the free models.'
  Say '  It is meant for a paid ChatGPT plan (Plus or higher). If you have one, you can ALSO use it inside OpenCode'
  Say '  without Codex: in OpenCode type /connect, choose OpenAI, then "ChatGPT Plus/Pro".'
  Say '  The course itself needs only the free AI. Without a ChatGPT plan, answer no.'
  if (Ask-YesNo '  Install Codex?') { $want += 'codex' }
  }
  if ($only -contains 'claude') {
  Say ''
  Say '--- Optional: Claude Code, the AI assistant from Anthropic  (recommended: no, unless you pay for Claude; about 0.4 GB) ---'
  Say '  Claude Code signs in with a paid Claude plan (Pro, Max or Ultra); it does not work with the free Claude plan.'
  Say '  It is the way Anthropic allows a Claude plan to be used for this kind of work: a Claude plan cannot be'
  Say '  connected to OpenCode. The course itself needs only the free AI. Without a paid Claude plan, answer no.'
  if (Ask-YesNo '  Install Claude Code?') { $want += 'claude' }
  }
  if ($only -contains 'articles') {
  Say ''
  Say '--- Optional: article-finder, an AI skill that finds research articles  (recommended: yes; about 0.1 GB) ---'
  Say '  Ask the AI assistant for an article by its DOI and it downloads a free, legal copy (open access only:'
  Say '  it never gets around a paywall), checks it is the right article, and keeps it in a folder ArticleLibrary.'
  Say '  The first time you use it, the AI asks for your email address: Unpaywall, Crossref and OpenAlex (the'
  Say '  services it asks) want one. It is kept only on this computer and sent only to those three services.'
  if (Ask-YesNo '  Install article-finder?') { $want += 'articles' }
  }
  if ($only -contains 'vibe') {
  Say ''
  Say '--- Optional: Mistral Vibe, a backup AI assistant  (recommended: no, unless your free AI often runs out; about 0.4 GB) ---'
  Say '  A separate AI assistant from Mistral, a French company, with its own free monthly allowance: something to'
  Say '  go on with when OpenCode''s free models have run out. It needs a free Mistral account (you sign in in the'
  Say '  browser the first time you type vibe). Mistral trains its AI on what free users send, unless you turn that'
  Say '  off: do that first (Part 9 of the student guide shows how). When the allowance is used up it stops until'
  Say '  next month and offers paid use: say no, and never enter a payment card.'
  if (Ask-YesNo '  Install Mistral Vibe?') { $want += 'vibe' }
  }
  if ($only -contains 'consult') {
  Say ''
  Say '--- Optional: consult, an AI skill for a second opinion  (recommended: no, unless you want it; about 0.1 GB) ---'
  Say '  Ask the AI assistant to "get a second opinion from the free model" on its work, and consult sends your'
  Say '  request to another AI model and checks that model really read the work before its answer counts.'
  Say '  With the free AI it asks one of OpenCode''s free models (say "the free model" when you ask), normally not the'
  Say '  one the assistant itself uses; its report says so when it was the same. A round takes several minutes. The first'
  Say '  time, it shows you exactly what would be sent where, and sends nothing until you say yes.'
  if (Ask-YesNo '  Install consult?') { $want += 'consult' }
  }
  return , $want
}
function Asked-Parts {   # the extras the student has answered (asked.txt), or none
  $f = Join-Path $StateDir 'asked.txt'
  if (-not (Test-Path -LiteralPath $f)) { return @() }
  return @("$(Get-Content -LiteralPath $f -Raw)" -split '\s+' | Where-Object { $_ })
}
function Save-Asked {   # remembers that the student answered the extras questions (an update never asks)
  if ($DryRun) { return }
  try { New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
        Set-Content -LiteralPath (Join-Path $StateDir 'asked.txt') -Value ($AskParts -join ' ') -Encoding ASCII } catch { Log "could not save the answers: $_" }
}
function Save-Parts {
  if ($DryRun) { return }
  $txt = if ($script:Parts.Count) { $script:Parts -join ' ' } else { 'none' }
  try { New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
        Set-Content -LiteralPath (Join-Path $StateDir 'parts.txt') -Value $txt -Encoding ASCII } catch { Log "could not save the parts: $_" }
}
function Load-Parts {   # the parts chosen last time; when nothing was chosen, what older setups installed (the numbered list)
  $f = Join-Path $StateDir 'parts.txt'
  $script:Parts = if (Test-Path -LiteralPath $f) { (Parse-Parts (Get-Content -LiteralPath $f -Raw)).want } else { $LegacyParts }
  # Until the student has answered the extras questions, a saved list never brings Codex or Claude Code (their answer
  # must be a typed yes): "all" saved by an older setup meant the parts of that time. The website tools (default yes)
  # stay when an unattended run saved them.
  if (-not (Test-Path -LiteralPath (Join-Path $StateDir 'asked.txt'))) { $script:Parts = @($script:Parts | Where-Object { $_ -notin 'codex', 'claude', 'vibe', 'consult' }) }
  # article-finder (added 2026-12-19), Mistral Vibe (2026-12-23) and consult (2026-12-24): an "all" saved by an older setup meant the parts of
  # that time, never these
  foreach ($np in 'articles', 'vibe', 'consult') {
    if ((Test-Path -LiteralPath $f) -and ("$(Get-Content -LiteralPath $f -Raw)" -match '\ball\b') -and ((Asked-Parts) -notcontains $np)) { $script:Parts = @($script:Parts | Where-Object { $_ -ne $np }) }
  }
  if ($NoGui) { $script:Parts = @($script:Parts | Where-Object { $GuiParts -notcontains $_ }) }
}
function Choose-Parts {
  $f = Join-Path $StateDir 'parts.txt'
  if ($Components) {
    $x = Parse-Parts $Components
    if ($x.bad.Count) { Say "Unknown part: $($x.bad -join ', '). Use any of: $($AllParts -join ', '), or all, or none."; exit 2 }
    $script:Parts = $x.want; Save-Parts; Save-Asked
  } elseif ((Test-Path -LiteralPath $f) -and -not $Choose) {
    Load-Parts
    # chosen with a setup from before 2026-11-16: the three newer extras are asked once (never by an update)
    $new = @($AskParts | Where-Object { (Asked-Parts) -notcontains $_ })   # extras added since the student last answered
    if ($new.Count -and -not ($Yes -or $FromUpdate -or $DryRun)) {
      Say ''; Say $(if ($new.Count -eq 1) { 'This version of the setup offers one more optional part.' } else { "This version of the setup offers $($new.Count) more optional parts." })
      $extra = Ask-Extras $new
      $base = @($script:Parts | Where-Object { $new -notcontains $_ })   # the answers decide only the parts just asked
      $script:Parts = (Parse-Parts ((@($base) + @($extra)) -join ' ')).want; Save-Parts; Save-Asked
    }
  }
  elseif ($FromUpdate) { $script:Parts = $LegacyParts }   # an update never adds a part (see $LegacyParts)
  elseif ($Yes) { $script:Parts = @($DefaultParts | Where-Object { -not ($NoGui -and $GuiParts -contains $_) }); Save-Parts }   # saved, so a later check and update know them
  else {
    Say ''
    Say 'What should the setup install? The AI assistant (OpenCode), Git and uv (for Python) are always installed.'
    for ($i = 0; $i -lt $MenuParts.Count; $i++) {
      $p = $MenuParts[$i]; $g = Part-Gb $p
      Say ('  {0}. {1,-44} {2}' -f ($i + 1), $PartInfo[$p].name, $(if ($g -eq 0) { 'already on this computer' } else { "about $g GB" }))
    }
    $picked = $MenuParts
    for ($try = 0; $try -lt 3; $try++) {
      $a = "$(Read-Host 'Press Enter to install all of them (recommended), or type the numbers you want, for example 1 3 (0 = none)')".Trim()
      if (-not $a) { $picked = $MenuParts; break }
      $nums = @($a -split '[,;\s]+' | Where-Object { $_ })
      if (@($nums | Where-Object { $_ -notmatch "^[0-$($MenuParts.Count)]$" }).Count) { Say "  Please type only numbers from the list (0 to $($MenuParts.Count))."; continue }
      $picked = @($nums | Where-Object { $_ -ne '0' } | ForEach-Object { $MenuParts[[int]$_ - 1] })
      if ($picked -contains 'rstudio' -and $picked -notcontains 'r') { Say '  RStudio needs R, so R is installed too.' }
      break
    }
    $extra = Ask-Extras
    if (@($extra | Where-Object { $_ -notin 'articles', 'vibe', 'consult' }).Count -and $picked -notcontains 'node') { Say '  Node.js is installed too: the tools you chose need it.' }
    $script:Parts = (Parse-Parts ((@($picked) + @($extra)) -join ' ')).want
    Save-Parts; Save-Asked
  }
  if ($NoGui) { $script:Parts = @($script:Parts | Where-Object { $GuiParts -notcontains $_ }) }
  $names = @($script:Parts | ForEach-Object { $PartInfo[$_].name })
  Say "  Installing: the AI assistant$(if ($names.Count) { ', ' + ($names -join ', ') })  (to change this: install-windows.cmd -Choose)"
}

# ---------- 3. core tools ----------------------------------------------------
function Install-Tools {
  Step '3/9  Core tools: Git, Node.js, uv (Python), R, RStudio, Quarto, VS Code'
  if ($env:MS_TEST_CRASH -eq 'tools') { throw 'test crash in step 3 (MS_TEST_CRASH)' }   # test hook: a crash mid-run
  Say '  Rule: this setup never upgrades or removes software that is already on this computer'
  Say '  (one exception: a VS Code add-on the course uses that is older than the course needs is updated).'
  Say '  Windows may ask "Do you want to allow this app to make changes?" - click Yes each time.'
  $tools = @()
  foreach ($t in (Tool-Defs)) {
    if ($t.part -eq 'core' -or (Has-Part $t.part)) { $tools += $t } elseif (-not ($NoGui -and $GuiParts -contains $t.part)) { Skip $t.name }
  }
  Add-UserPath (Join-Path $env:USERPROFILE '.local\bin')     # uv's own folder
  # VS Code keeps its add-ons and settings in these folders; when the setup brings the first VS Code, they are its too
  $codeData = @(Code-DataDirs | Where-Object { -not (Test-Path -LiteralPath $_) })
  foreach ($t in $tools) {
    $script:SeenBefore = $null   # set just before this tool's winget try (Was-There)
    $found = Find-Tool $t
    if ($found -and $t.name -eq 'R') {
      $rv = R-Version $found
      if ($rv -and $rv -lt $RMin) {   # too old for the course packages: use or install a current R next to it
        $cur = Find-CurrentR
        if ($cur) { Put-PathFirst $cur; Ok 'R' "R $(R-Version $cur) is used ($cur); your older R $rv stays"; continue }
        Say "  Your R ($rv) is too old for the course packages. Installing the current R next to it, for this account only (your old R stays)."
        if ($DryRun) { Say '  [dry-run] download the current R from CRAN and install it for this account'; continue }
        $rdir = Install-RDirect
        if ($rdir) { Record-Install 'r' 'inno' $rdir; Put-PathFirst (Join-Path $rdir 'bin'); Ok 'R' "installed R $(R-Version (Join-Path $rdir 'bin')) for this account; your older R $rv stays" }
        else { Fail 'R' "could not install the current R next to R $rv; see $LogFile" }
        continue
      }
    }
    if ($found) {
      if ($t.cmd -and -not (Have $t.cmd)) { Add-UserPath $found; Ok $t.name "already on this computer, now usable from this account ($found)" }
      else { Ok $t.name 'already installed' }
      continue
    }
    if ($DryRun) { Say "  [dry-run] winget install $($t.id) (just for this account if possible)"; continue }
    $ghOnly = $t.name -in 'Git', 'Quarto', 'uv'   # winget fetches these from GitHub
    # every winget flag starts clean for each tool: a skipped winget (GitHub blocked) would otherwise read the last
    # tool's, and one "No" to an admin prompt made every later tool say permission was refused (cross-model review 2026-12-05)
    $script:SeenBefore = @(Direct-Dirs)   # a direct-route folder missing now and there after a failed winget try is that try's
    $script:WingetFresh = $false; $script:WingetTimedOut = $false; $script:WingetCancelled = $false; $script:ArpBefore = @()
    $wingetOk = (-not ($ghOnly -and $script:Blocked -contains 'github.com')) -and (Winget-Install $t.id)
    if ($wingetOk) { $found = Find-Tool $t }
    # every winget try failed, but one ran out of time and the program is here now: that try installed it, when Windows'
    # list of programs grew meanwhile (a program the student had that Find-Tool missed adds nothing to it; d-026edc e)
    elseif ($script:WingetTimedOut -and ($found = Find-Tool $t)) {
      $wingetOk = $true; $script:WingetFresh = [bool](Arp-Grew)
      Log "winget $($t.id) ran out of time but $($t.name) is here now: $(if ($script:WingetFresh) { 'counted as installed by this setup' } else { 'Windows lists no new program, so it was here before' })" }
    # winget said it installed the program, but it is not where the setup looks (a portable Node.js under WinGet\Packages):
    # recorded all the same, so the uninstall asks winget to remove it (d-026edc b); the second route below still runs
    if ($wingetOk -and -not $found -and $script:WingetFresh) { Record-Install $t.part 'winget' $t.id; Log "winget installed $($t.id) but $($t.name) was not found: recorded, so the uninstall asks winget to remove it" }
    if ($wingetOk -and $found) {
      if ($script:WingetFresh) { Record-Install $t.part 'winget' $t.id; if ($t.name -eq 'VS Code') { foreach ($d in $codeData) { Record-Install 'vscode' 'dir' $d } } }
      if ($t.cmd) { Add-UserPath $found }; Ok $t.name 'installed' }
    # every tool with a second route below must be in this list, or a winget "success" without the program never reaches
    # that route (VM 2026-12-04: Node.js and R were missing from it; tests/winget-timeout.ps1 checks the list)
    elseif ($wingetOk -and $t.name -notin 'uv', 'Git', 'Quarto', 'RStudio', 'VS Code', 'Node.js', 'R') { Fail $t.name "winget reported success but $($t.exe) was not found; see $LogFile" }
    # winget failed, or said "installed" but the program is missing: try the direct download
    elseif ($t.name -eq 'uv' -and (Install-UvDirect)) {
      foreach ($e in 'uv.exe', 'uvx.exe', 'uvw.exe') { Record-Install 'core' 'file' (Join-Path $env:USERPROFILE ".local\bin\$e") }
      Add-UserPath (Join-Path $env:USERPROFILE '.local\bin'); Ok 'uv' 'installed (direct download)' }
    elseif ($t.name -eq 'Node.js' -and ($ndir = Install-NodeDirect)) { Record-Install 'node' 'dir' $ndir; Add-UserPath $ndir 'node'; Ok 'Node.js' "installed $((& (Join-Path $ndir 'node.exe') --version) 2>$null) for this account (direct download from nodejs.org)" }
    elseif ($t.name -eq 'Git' -and (Install-GitDirect)) { Record-Install 'core' 'dir' (Join-Path $env:LOCALAPPDATA 'Programs\MinGit'); Add-UserPath (Join-Path $env:LOCALAPPDATA 'Programs\MinGit\cmd'); Ok 'Git' 'installed for this account (MinGit, direct download)' }
    elseif ($t.name -eq 'RStudio' -and (Install-RStudioDirect)) {
      Record-Install 'rstudio' 'dir' (Join-Path $env:LOCALAPPDATA 'Programs\RStudio')
      Record-Install 'rstudio' 'file' (Join-Path ([Environment]::GetFolderPath('Programs')) 'RStudio.lnk')
      Ok 'RStudio' 'installed for this account (direct download; in the Start menu)' }
    elseif ($t.name -eq 'R' -and ($rdir = Install-RDirect)) { Record-Install 'r' 'inno' $rdir; Add-UserPath (Join-Path $rdir 'bin'); Ok 'R' 'installed for this account (direct download from CRAN)' }
    elseif ($t.name -eq 'Quarto' -and ($qbin = Install-QuartoDirect)) {
      if ($qbin -like "$env:LOCALAPPDATA\Programs\Quarto\*") { Record-Install 'quarto' 'dir' (Join-Path $env:LOCALAPPDATA 'Programs\Quarto') }
      else { Record-Install 'quarto' 'path' $qbin }   # the Quarto inside RStudio: only the PATH entry is this setup's
      Add-UserPath $qbin
      Ok 'Quarto' "installed for this account ($(if ($qbin -like '*RStudio*') { 'the Quarto inside RStudio' } else { 'direct download' }))" }
    elseif ($t.name -eq 'VS Code' -and ($vdir = Install-VSCodeDirect)) {
      Record-Install 'vscode' 'inno' $vdir; foreach ($d in $codeData) { Record-Install 'vscode' 'dir' $d }
      Add-UserPath (Join-Path $vdir 'bin'); Ok 'VS Code' 'installed for this account (direct download from Microsoft)' }
    elseif ($script:WingetCancelled) { Fail $t.name "Windows asked for administrator permission and it was not given, so $($t.name) was not installed. Run the setup again and click Yes; see $LogFile" }
    else { Fail $t.name "winget could not install $($t.id); see $LogFile" }
  }
  Use-QuartoPlainPath
  Use-PlainTemp
  if (Has-Part 'vscode') { Install-CodeExtensions }
  if ($DryRun) { return }
  if ((Find-Tool (Tool-Def 'uv')) -and @(Get-Content -LiteralPath (Join-Path $StateDir 'installed.tsv') -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_ -match "^core`t(winget`tastral-sh\.uv|file`t.*\\uv\.exe)$" }).Count) {
    Record-Install 'core' 'uvdata' 'Python and downloads kept by uv'
  }
  if (-not (Has-Part 'r')) { return }
  if (Have 'Rscript') { Ok 'R on PATH' (Get-Command Rscript).Source } else { Fail 'R on PATH' 'Rscript not found' }
}

# ---------- 4. OpenCode -------------------------------------------------------
function Remove-OldOpenCode {
  # Setups before 2026-11-30 put OpenCode 1.x in this folder of their own and on PATH. It would start instead of the
  # new one, and OpenCode's updater does not recognise it: remove it (the folder only when empty) and its PATH entry.
  $old = Join-Path $env:LOCALAPPDATA 'Programs\opencode-cli'
  if (-not (Test-Path -LiteralPath $old)) { return }
  # only when the setup's record names that folder as its own, as on the Mac (d-1716fb): a student's own copy stays (the
  # new one comes first on PATH anyway, OpenCode-First)
  $rec = @(Get-Content -LiteralPath (Join-Path $StateDir 'installed.tsv') -Encoding UTF8 -ErrorAction SilentlyContinue)
  if (-not ($rec | Where-Object { $_ -ieq "core`tdir`t$old" })) { Log "kept $old (not installed by this setup)"; return }
  if ($DryRun) { Say "  [dry-run] remove the older OpenCode in $old"; return }
  $exe = Join-Path $old 'opencode.exe'
  try { if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force -ErrorAction Stop } }
  catch { Warn 'OpenCode (older copy)' "could not remove $exe (is OpenCode still open?); close it and run the setup again"; return }
  try { [IO.Directory]::Delete($old) } catch {}   # refuses a folder that is not empty
  if (Test-Path -LiteralPath $old) { Log "kept $old (not empty)"; return }
  $o = $old.TrimEnd('\').ToLowerInvariant()
  $raw = Get-UserPathRaw
  $keep = @(Split-PathList $raw | Where-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLowerInvariant() -ne $o })
  if ($keep.Count -lt @(Split-PathList $raw).Count) { Set-UserPathRaw ($keep -join ';') }
  $env:Path = (@($env:Path.Split(';') | Where-Object { $_ -and $_.TrimEnd('\').ToLowerInvariant() -ne $o })) -join ';'
  Log "removed the older OpenCode in $old and its PATH entry"
}
function OpenCode-First($binDir) {
  # a new terminal must start this OpenCode: a folder earlier on this account's PATH may hold another one (npm's 1.x)
  $b = $binDir.TrimEnd('\').ToLowerInvariant()
  $names = 'opencode.exe', 'opencode.cmd', 'opencode.bat', 'opencode.ps1'
  $before = $null
  foreach ($d in @(Split-PathList (Get-UserPathRaw))) {
    $x = [Environment]::ExpandEnvironmentVariables($d).TrimEnd('\')
    if ($x.ToLowerInvariant() -eq $b) { break }
    if (@($names | Where-Object { Test-Path -LiteralPath (Join-Path $x $_) }).Count) { $before = $x; break }
  }
  if ($before -and -not $DryRun) {
    $rest = @(Split-PathList (Get-UserPathRaw) | Where-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLowerInvariant() -ne $b })
    Set-UserPathRaw ((@($binDir) + $rest) -join ';')
    Log "moved $binDir to the front of the user PATH (another OpenCode is in $before)"
  }
  $env:Path = "$binDir;" + ((@($env:Path.Split(';') | Where-Object { $_ -and $_.TrimEnd('\').ToLowerInvariant() -ne $b })) -join ';')
  # a folder of the computer-wide PATH always comes before this account's own folders
  foreach ($d in @(Split-PathList ([string][Environment]::GetEnvironmentVariable('Path', 'Machine')))) {
    $x = [Environment]::ExpandEnvironmentVariables($d).TrimEnd('\')
    if ($x -and @($names | Where-Object { Test-Path -LiteralPath (Join-Path $x $_) }).Count) {
      Warn 'OpenCode command line' "another OpenCode (in $x) starts first in a new terminal; remove it, or start $binDir\opencode.exe"
      return $false
    }
  }
  return $true
}
function Install-OpenCode {
  Step "4/9  OpenCode $OpenCodeMin or newer (AI assistant)"
  $base = "https://github.com/anomalyco/opencode/releases/download/v$OpenCodePin"
  $isArm = ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64')
  $binDir = OpenCode-BinDir
  $ocHome = Split-Path -Parent $binDir
  $ours = Join-Path $binDir 'opencode.exe'
  $oldDir = Join-Path $env:LOCALAPPDATA 'Programs\opencode-cli'   # where setups before 2026-11-30 put OpenCode 1.x
  $current = ''; $where = ''
  if (Have 'opencode') { $where = "$((Get-Command opencode | Select-Object -First 1).Source)"; $current = OpenCode-ExeVersion 'opencode' }
  $oursV = if (Test-Path -LiteralPath $ours) { OpenCode-ExeVersion $ours } else { '' }
  if (-not $current -and -not (Test-Path -LiteralPath $ocHome) -and -not (Test-Path -LiteralPath $oldDir)) {
    # a first OpenCode on this account: the uninstall may remove the settings and chats it keeps
    foreach ($d in '.local\share\opencode', '.config\opencode', '.cache\opencode', '.local\state\opencode') {
      if (-not (Test-Path -LiteralPath (Join-Path $env:USERPROFILE $d))) { Record-Install 'core' 'dir' (Join-Path $env:USERPROFILE $d) }
    }
  }
  $ready = $false
  if ((OpenCode-AtLeast $current) -and -not $where.StartsWith($oldDir, [StringComparison]::OrdinalIgnoreCase)) {
    Ok 'OpenCode command line' "version $current already installed"; $ready = $true
  } elseif (OpenCode-AtLeast $oursV) {
    Add-UserPath $binDir; $null = OpenCode-First $binDir
    Ok 'OpenCode command line' "version $oursV already installed"; $ready = $true
  } elseif ((Test-Path -LiteralPath $ours) -and -not $oursV -and -not $DryRun) {
    # it is there but did not say its version: it may be a newer one OpenCode updated itself to; never replace it blindly
    Warn 'OpenCode command line' "$ours did not say its version, so it was left as it is. Type: opencode --version"
  } else {
    if ($current) { Log "OpenCode $current found ($where): older than $OpenCodeMin, installing $OpenCodePin in $binDir" }
    $asset = if ($isArm) { 'opencode-windows-arm64.zip' } else { 'opencode-windows-x64-baseline.zip' }
    $zip = Join-Path $env:TEMP $asset
    $x = Join-Path $env:TEMP 'opencode-x'; Remove-Item -Recurse -Force -LiteralPath $x -ErrorAction SilentlyContinue
    $got = $false
    if ($DryRun) { Say "  [dry-run] download $base/$asset to $binDir" }
    elseif ($script:Blocked -notcontains 'github.com' -and (Download "$base/$asset" $zip)) {
      try { Expand-Archive -LiteralPath $zip -DestinationPath $x -Force; $got = $true } catch { Log "unzip failed: $_" }
    }
    if (-not $DryRun -and -not $got) {
      # same program, published as an npm package: npm's own site, then a mirror reachable from China (it redirects)
      $pkg = if ($isArm) { 'cli-windows-arm64' } else { 'cli-windows-x64-baseline' }
      $tgz = Join-Path $env:TEMP "$pkg.tgz"
      foreach ($reg in 'https://registry.npmjs.org', 'https://registry.npmmirror.com') {
        if (Download "$reg/@opencode/$pkg/-/$pkg-$OpenCodePin.tgz" $tgz) {
          New-Item -ItemType Directory -Force -Path $x | Out-Null
          & tar.exe -xzf $tgz -C $x 2>&1 | ForEach-Object { Log $_ }
          if (Get-ChildItem -LiteralPath $x -Recurse -Filter 'opencode.exe') { $got = $true; Log "OpenCode from $reg"; break }
        }
      }
    }
    if ($got) {
      $exe = Get-ChildItem -LiteralPath $x -Recurse -Filter 'opencode.exe' | Select-Object -First 1
      if ($exe -and -not (Signed-By $exe.FullName 'OpenCode')) { Not-Signed 'OpenCode' $exe.FullName 'OpenCode command line'; $script:Failed++; return }
      if (-not (Test-Path -LiteralPath $ocHome)) { Record-Install 'core' 'dir' $ocHome }   # made by this setup: the uninstall removes it
      New-Item -ItemType Directory -Force -Path $binDir | Out-Null
      if ($exe) { Copy-Item -LiteralPath $exe.FullName -Destination $ours -Force }
      Add-UserPath $binDir
      $v = OpenCode-ExeVersion $ours
      if (OpenCode-AtLeast $v) { Ok 'OpenCode command line' "installed $v"; $ready = $true; $null = OpenCode-First $binDir }
      else { Fail 'OpenCode command line' "installed but does not start (it answered '$v')" }
    } elseif (-not $DryRun) { Fail 'OpenCode command line' "download failed from GitHub and from npm; see $LogFile" }
  }
  if ($ready) { Remove-OldOpenCode }
  if ($NoGui) { return }
  $entries = @(OpenCode-DesktopEntries)
  $now =@($entries | Where-Object { Desktop-IsCurrent $_ })
  if ($now.Count) { Ok 'OpenCode desktop app' $(if ($now[0].DisplayVersion) { "version $($now[0].DisplayVersion) already installed" } else { 'already installed' }); return }
  $app = if ($isArm) { 'opencode-desktop-win-arm64.exe' } else { 'opencode-desktop-win-x64.exe' }
  $setup = Join-Path $env:TEMP $app
  if ($DryRun) { Say "  [dry-run] install $app"; return }
  if ($script:Blocked -contains 'github.com') { Warn 'OpenCode desktop app' 'GitHub is blocked here, so only the command-line OpenCode is installed (type opencode in a terminal). Run this again on another network to add the app.'; return }
  # an older app the setup installed itself is the setup's again after the update; the student's own stays unrecorded
  $f = Join-Path $StateDir 'installed.tsv'
  $theirs = $entries.Count -and -not ((Test-Path -LiteralPath $f) -and (@(Get-Content -LiteralPath $f -Encoding UTF8) -contains "core`tapp`tOpenCode*"))
  $got = Download "$base/$app" $setup
  if ($got -and -not (Signed-By $setup 'OpenCode')) { Not-Signed 'OpenCode' $setup 'OpenCode desktop app'; $script:Failed++; return }
  if (-not $got) { Fail 'OpenCode desktop app' 'download failed'; return }
  $appDir = Join-Path $env:LOCALAPPDATA 'Programs\ai.opencode.desktop'; $had = Test-Path -LiteralPath $appDir
  # per-user silent install, no administrator needed. 30 minutes like the other installers: 10 ran out twice on a slow
  # computer (VM 2026-11-15 and 2026-12-04)
  $code = Run-Native $setup @('/S') 1800
  if ($code -eq 0) {
    # an older app (1.x) in another folder than the 2.x app's: removed only now that the new app is in place (d-cc698e:
    # a failed install used to leave the student with no app), so two apps are not left
    $removed = 0
    foreach ($e in $entries) {
      $cmd = "$($e.QuietUninstallString)"
      if (-not $cmd -or $cmd -match '\\ai\.opencode\.desktop\\') { continue }
      if ("$($e.PSPath)" -like '*HKEY_LOCAL_MACHINE*') { Log "older OpenCode app for all accounts kept (needs administrator): $($e.DisplayName)"; continue }
      if ($cmd -match '^\s*"([^"]+)"\s*(.*)$') { $uexe = $Matches[1]; $rest = $Matches[2] } else { $uexe = ($cmd -split ' ', 2)[0]; $rest = "$(($cmd -split ' ', 2)[1])" }
      $uc = Run-Native $uexe @($rest -split '\s+' | Where-Object { $_ }) 600
      Log "older OpenCode app $($e.DisplayName) $($e.DisplayVersion): its uninstaller returned $uc"
      $removed++
    }
    # the old uninstaller may remove a Start-menu entry of the same name: the new installer once more puts it back
    if ($removed) { $code2 = Run-Native $setup @('/S') 600; if ($code2 -ne 0) { Log "OpenCode app re-run after removing the old app: exit $code2" } }
    if (-not $theirs) { Record-Install 'core' 'app' 'OpenCode*' }
    Ok 'OpenCode desktop app' $(if ($entries.Count) { "updated to $OpenCodePin (it updates itself from now on)" } else { 'installed (Start menu: OpenCode)' })
  } else {
    if (-not $theirs -and -not $had -and (Test-Path -LiteralPath $appDir)) { Record-Install 'core' 'app' 'OpenCode*' }   # its Windows entry, if it got that far
    Record-Leftover 'core' 'dir' $appDir $had
    Fail 'OpenCode desktop app' "installer exit code $code"
  }
}

# ---------- 4b. optional: website tools, Codex, Claude Code (owner request 2026-11-16) -----------------
# Everything goes into folders of this account (no admin): the GitHub CLI from its official zip (SHA-256 checked), the
# rest with npm into %LOCALAPPDATA%\Programs\metascience-<part>, so the uninstall can remove exactly that folder.
$GhSha256 = @{ amd64 = '08c06d10482f12c478018cd259f64acbd5f625712cadf331aad19ba973c879e5'; arm64 = 'd56fbf5b9ad32e5985e3e7e1d8f4d28ae2994618986cd2cba9b50ac710dffe01' }
function Node-Version {   # the Node.js version here as [version], or $null
  if (-not (Have 'node')) { return $null }
  $v = "$((& node --version) 2>$null)".Trim()
  if ($v -match '^v?(\d+\.\d+\.\d+)') { return [version]$Matches[1] }
  return $null
}
function Install-GhCli {
  if (Is-Tool 'gh') { Ok 'GitHub CLI' 'already installed'; return }
  if (Have 'gh') { Not-Tool 'gh' 'GitHub CLI'; return }
  $dir = Join-Path $env:LOCALAPPDATA 'Programs\GitHubCLI'
  if ($DryRun) { Say "  [dry-run] download GitHub CLI $GhVersion into $dir"; return }
  if ($script:Blocked -contains 'github.com') { Warn 'GitHub CLI' 'GitHub is blocked on this network; run the setup again on another network to add it'; return }
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
  $zip = Join-Path $env:TEMP "gh_$GhVersion.zip"
  if (-not (Download "https://github.com/cli/cli/releases/download/v$GhVersion/gh_${GhVersion}_windows_$arch.zip" $zip)) { Fail 'GitHub CLI' "download failed; see $LogFile"; return }
  $sha = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($sha -ne $GhSha256[$arch]) { Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue; Fail 'GitHub CLI' 'the download does not match its published checksum, so it was not installed'; return }
  $new = -not (Test-Path -LiteralPath $dir)
  try { Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force } catch { Log "GitHub CLI unpack failed: $_" }
  Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
  if ($new -and (Test-Path -LiteralPath $dir)) { Record-Install 'web' 'dir' $dir }
  $bin = Join-Path $dir 'bin'
  if (Test-Path -LiteralPath (Join-Path $bin 'gh.exe')) {
    $signin = Join-Path $env:APPDATA 'GitHub CLI'   # recorded only when gh is in place (see Install-Extras)
    if (-not (Test-Path -LiteralPath $signin)) { Record-Install 'web' 'dir' $signin }
    Add-UserPath $bin 'web'; Ok 'GitHub CLI' "installed $GhVersion"
  }
  else { Fail 'GitHub CLI' "could not unpack it; see $LogFile" }
}
function Npm-Install($part, [string[]]$pkgs) {   # $true when npm installed them into this part's own folder
  $prefix = Join-Path $env:LOCALAPPDATA "Programs\metascience-$part"
  if ($DryRun) { Say "  [dry-run] npm install --global --prefix $prefix $($pkgs -join ' ')"; return $true }
  $npm = Get-Command 'npm.cmd' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $npm) { Log 'npm.cmd not found'; return $false }
  $new = -not (Test-Path -LiteralPath $prefix)
  $cache = Join-Path $env:TEMP 'metascience-npm-cache'   # a throw-away download cache: no copy is left behind
  $code = 1
  # the mirror is for networks that block npm's site; it can lag behind (a missing version), so npm's site gets a second try
  foreach ($reg in 'https://registry.npmjs.org', 'https://registry.npmmirror.com', 'https://registry.npmjs.org') {
    $code = Run-Native $npm.Source (@('install', '--global', '--prefix', "`"$prefix`"", '--cache', "`"$cache`"", '--registry', $reg,
                                      '--no-fund', '--no-audit', '--loglevel=error') + $pkgs) 1800
    if ($code -eq 0) { Log "npm: $($pkgs -join ' ') from $reg"; break }
    Log "npm install from $reg exit $code"
  }
  Remove-Item -LiteralPath $cache -Recurse -Force -ErrorAction SilentlyContinue
  if ($new -and (Test-Path -LiteralPath $prefix)) { Record-Install $part 'dir' $prefix }
  if ($code -eq 0) { Add-UserPath $prefix $part }
  return ($code -eq 0)
}
function Install-NpmTools($part, $tools, $minNode) {   # $tools: @{ pkg; cmd; name } each; a tool already here is kept as it is
  $todo = @(); foreach ($t in $tools) { if (Is-Tool $t.cmd) { Ok $t.name 'already installed' } elseif (Have $t.cmd) { Not-Tool $t.cmd $t.name } else { $todo += $t } }
  if (-not $todo.Count) { return }
  $nv = Node-Version
  if (-not $DryRun -and -not ($nv -and $nv -ge [version]$minNode)) {
    # too old: the setup never upgrades it; missing: Node.js itself failed to install (its own line says why)
    $why = if ($nv) { "Node.js $nv is too old; it needs Node.js $minNode or newer (this setup never upgrades software that is already here)" }
           else { "it needs Node.js, which is not installed (see the Node.js line above)" }
    foreach ($t in $todo) { Fail $t.name $why }
    return
  }
  foreach ($t in $todo) {   # one at a time: one tool that cannot be installed never takes the others with it
    if ($t.github -and $script:Blocked -contains 'github.com') { Warn $t.name 'its installer needs GitHub, which is blocked on this network; run the setup again on another network to add it'; continue }
    if (Npm-Install $part @($t.pkg)) {
      if ($DryRun -or (Have $t.cmd)) { Ok $t.name 'installed' } else { Fail $t.name "npm finished but '$($t.cmd)' was not found; see $LogFile" }
    } else { Fail $t.name "npm could not install it; see $LogFile" }
  }
}
function Install-Vibe {   # Mistral Vibe with uv; one already on this computer is kept as it is
  if (Is-Tool 'vibe') { Ok 'Mistral Vibe' 'already installed'; return }
  if (Have 'vibe') { Not-Tool 'vibe' 'Mistral Vibe'; return }
  if ($DryRun) { Say "  [dry-run] uv tool install --compile-bytecode --python 3.12 --exclude-newer $VibeCutoff $VibePkg"; return }
  if (-not (Have 'uv')) { Fail 'Mistral Vibe' 'uv is not installed, so it cannot be installed'; return }
  $tools = "$((& uv tool dir) 2>$null | Select-Object -First 1)".Trim(); $bin = "$((& uv tool dir --bin) 2>$null | Select-Object -First 1)".Trim()
  if (-not $tools -or -not $bin) { Fail 'Mistral Vibe' "uv did not say where it keeps its tools; see $LogFile"; return }
  # uv writes uv-receipt.toml last: a folder with it is a finished install, one without it was left by a run that was cut off
  $vdir = Join-Path $tools 'mistral-vibe'; $cut = $false
  if (Test-Path -LiteralPath $vdir) {
    $f = Join-Path $StateDir 'installed.tsv'
    $ours = (Test-Path -LiteralPath $f) -and (@(Get-Content -LiteralPath $f -Encoding UTF8) -contains "vibe`tdir`t$vdir")
    if (Test-Path -LiteralPath (Join-Path $vdir 'uv-receipt.toml')) {
      # the student's own, which this terminal cannot find: another version is never put over it
      if (-not $ours) { Warn 'Mistral Vibe' "already installed with uv, but this terminal does not find it ($bin); kept as it is"; return }
    } else { $cut = $true }
  }
  # what it brings: its folder, its commands, and its sign-in and settings (made the first time it is used)
  $made = @(, @('dir', (Join-Path $tools 'mistral-vibe'))) + @('vibe', 'vibe-acp', 'vibe-app-server' | ForEach-Object { , @('file', (Join-Path $bin "$_.exe")) })
  $made = @($made | Where-Object { $cut -or -not (Test-Path -LiteralPath $_[1]) })
  $home2 = Join-Path $env:USERPROFILE '.vibe'
  $newHome = -not (Test-Path -LiteralPath $home2); $said = 'installed'
  # --compile-bytecode: Python's files are prepared now. Otherwise Vibe does it at its first start, which on a slow laptop
  # passed Vibe's own 30-second limit (its sign-out failed so on 2026-12-23)
  $from = @(Get-Content -LiteralPath $LogFile -Encoding UTF8 -ErrorAction SilentlyContinue).Count
  $code = Run-Native 'uv' @('tool', 'install', '--compile-bytecode', '--python', '3.12', '--exclude-newer', $VibeCutoff, $VibePkg) 1800
  # without the date limit only when that is what failed (a mirror that does not give upload dates; uv's words, 2026-12-31).
  # After a lost connection or a full disk the tested packages stay the ones to install: run the setup again
  $dates = $code -ne 0 -and @(Get-Content -LiteralPath $LogFile -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -Skip $from | Where-Object { $_ -match 'missing an upload date|filtered by .exclude-newer' }).Count
  if ($dates) { Log "uv tool install with the date limit: exit $code; once more with the version only"
                     $code = Run-Native 'uv' @('tool', 'install', '--compile-bytecode', '--python', '3.12', $VibePkg) 1800
                     $said = 'installed, with the newest supporting packages instead of the tested ones' }
  foreach ($m in $made) { if (Test-Path -LiteralPath $m[1]) { Record-Install 'vibe' $m[0] $m[1] } }
  if ($code -ne 0) { Fail 'Mistral Vibe' "uv could not install it; see $LogFile"; return }
  if ($newHome) { Record-Install 'vibe' 'dir' $home2 }   # only now: after a failed install a sign-in made there is the student's own
  Add-UserPath $bin   # uv's own folder for commands: it belongs to the AI part, like uv
  if (Is-Tool 'vibe') { Ok 'Mistral Vibe' $said } else { Fail 'Mistral Vibe' "installed, but 'vibe' does not start; see $LogFile" }
}
function Missing-Of($paths) { @($paths | Where-Object { -not (Test-Path -LiteralPath $_) }) }
function Install-Extras {
  # A tool's sign-in and settings folder is recorded only when this setup installed the tool and the folder was not there
  # before. Never when the install failed: the student may install and sign in by themselves later, and the uninstall
  # would delete that sign-in (review 2026-12-23).
  Step '4b/9  Optional: website tools, Codex, Claude Code, Mistral Vibe'
  foreach ($p in 'web', 'codex', 'claude', 'vibe') { if (-not (Has-Part $p)) { Skip $PartInfo[$p].name } }
  if (Has-Part 'web') {
    # their sign-ins (paths read from each tool's own code, 2026-11-16)
    $signins = @{ vercel = @((Join-Path $env:APPDATA 'com.vercel.cli'), (Join-Path $env:LOCALAPPDATA 'com.vercel.cli'))
                  neonctl = @(Join-Path $env:USERPROFILE '.config\neon'); railway = @(Join-Path $env:USERPROFILE '.railway') }
    $new = @{}; foreach ($c in $signins.Keys) { if (-not (Have $c)) { $new[$c] = Missing-Of $signins[$c] } }
    Install-GhCli; Install-NpmTools 'web' $WebTools '20.19.0'
    foreach ($c in $new.Keys) { if (Is-Tool $c) {   # it answers as itself, not only a command of that name
      foreach ($d in $new[$c]) { Record-Install 'web' 'dir' $d } } }
  }
  if (Has-Part 'codex') {
    $new = @(); if (-not (Have 'codex')) { $new = Missing-Of (Join-Path $env:USERPROFILE '.codex') }   # its sign-in and settings
    Install-NpmTools 'codex' @(@{ pkg = $CodexPkg; cmd = 'codex'; name = 'Codex' }) '20.19.0'
    if (Is-Tool 'codex') { foreach ($d in $new) { Record-Install 'codex' 'dir' $d } }
  }
  if (Has-Part 'claude') {
    $new = @()   # its sign-in and settings, when this is the first Claude Code on this account
    if (-not (Have 'claude')) { $new = Missing-Of @((Join-Path $env:USERPROFILE '.claude'), (Join-Path $env:USERPROFILE '.claude.json')) }
    Install-NpmTools 'claude' @(@{ pkg = $ClaudePkg; cmd = 'claude'; name = 'Claude Code' }) '22.0.0'
    if (Is-Tool 'claude') { foreach ($d in $new) { Record-Install 'claude' $(if ($d -like '*.json') { 'file' } else { 'dir' }) $d } }
  }
  if (Has-Part 'vibe') { Install-Vibe }
  if (Has-Part 'web')    { Say '  Website tools: nothing to sign in to now. When you want to publish, follow Part 6 of the student guide.' }
  if (Has-Part 'codex')  { Say '  Codex: type codex in a terminal, choose "Sign in with ChatGPT", and sign in in the browser.' }
  if (Has-Part 'claude') { Say '  Claude Code: type claude in a terminal and sign in with your Claude account in the browser.' }
  if (Has-Part 'vibe')   { Say '  Mistral Vibe: turn off training on your data first (Part 9 of the student guide), then type vibe in a terminal.' }
}

# ---------- 6b. optional: article-finder, an AI skill (added 2026-12-19) ------------------------------------------
# Downloaded by the course helper from article-finder's public release (pinned version, SHA-256 checked there:
# lib\course_setup.py AF_VERSION/AF_SHA256) and installed by article-finder's own installer, which copies it into the
# AI assistants' skill folders and never overwrites a different skill of that name.
function AF-Dirs {   # where article-finder's installer puts it (Claude Code, Codex, OpenCode)
  @((Join-Path $env:USERPROFILE '.claude\skills\article-finder'), (Join-Path $env:USERPROFILE '.agents\skills\article-finder'),
    (Join-Path $env:USERPROFILE '.config\opencode\skills\article-finder'))
}
function Install-ArticleFinder {
  Step '6b/9  Optional: article-finder (an AI skill that finds open-access articles)'
  if (-not (Has-Part 'articles')) { Skip $PartInfo['articles'].name; return }
  if ($DryRun) { Say '  [dry-run] download article-finder (checksum checked) and install it for the AI assistant'; return }
  if ($script:Blocked -contains 'github.com') { Warn 'article-finder' 'GitHub is blocked on this network; run the setup again on another network to add it'; return }
  if (-not (Have 'uv')) { Fail 'article-finder' 'uv is not installed, so it cannot be installed'; return }
  $agents = @('opencode'); if (Has-Part 'claude') { $agents += 'claude' }; if (Has-Part 'codex') { $agents += 'codex' }
  $before = @(AF-Dirs | Where-Object { Test-Path -LiteralPath $_ })
  $cfg = Join-Path $env:APPDATA 'article-finder'   # its settings (the email address), made the first time it is used
  $hadCfg = Test-Path -LiteralPath $cfg
  $rc = Py @('article-finder', '--agents', ($agents -join ','))
  $made = $false
  foreach ($d in (AF-Dirs)) { if (($before -notcontains $d) -and (Test-Path -LiteralPath $d)) { Record-Install 'articles' 'dir' $d; $made = $true } }
  # recorded only when this run made a skill folder: a different skill of that name, or one the student installed, keeps its settings
  if ($made -and -not $hadCfg) { Record-Install 'articles' 'dir' $cfg }
  if ($rc -eq 0) { Ok 'article-finder' 'installed; ask the AI assistant to find an article by its DOI' }
  elseif ($rc -eq 3) { Warn 'article-finder' 'a different skill called article-finder is already there; it was left as it is' }
  else { Fail 'article-finder' "could not be installed; see the lines above and $LogFile" }
}

# ---------- 6c. optional: consult, an AI skill (added 2026-12-20) ------------------------------------------------
# The same way as 6b: consult's public release (pinned, SHA-256 checked in lib\course_setup.py CONSULT), installed by
# consult's own installer. Its settings and consent records go to its own folder, made the first time it is used.
function Consult-Dirs {   # where consult's installer puts it (Claude Code, Codex, OpenCode)
  @((Join-Path $env:USERPROFILE '.claude\skills\consult'), (Join-Path $env:USERPROFILE '.agents\skills\consult'),
    (Join-Path $env:USERPROFILE '.config\opencode\skills\consult'))
}
function Install-Consult {
  Step '6c/9  Optional: consult (an AI skill: a second opinion from another AI model)'
  if (-not (Has-Part 'consult')) { Skip $PartInfo['consult'].name; return }
  if ($DryRun) { Say '  [dry-run] download consult (checksum checked) and install it for the AI assistant'; return }
  if ($script:Blocked -contains 'github.com') { Warn 'consult' 'GitHub is blocked on this network; run the setup again on another network to add it'; return }
  if (-not (Have 'uv')) { Fail 'consult' 'uv is not installed, so it cannot be installed'; return }
  $agents = @('opencode'); if (Has-Part 'claude') { $agents += 'claude' }; if (Has-Part 'codex') { $agents += 'codex' }
  $before = @(Consult-Dirs | Where-Object { Test-Path -LiteralPath $_ })
  $cfg = Join-Path $env:APPDATA 'consult'   # its settings and consent records, made the first time it is used
  $hadCfg = Test-Path -LiteralPath $cfg
  $rc = Py @('consult', '--agents', ($agents -join ','))
  $made = $false
  foreach ($d in (Consult-Dirs)) { if (($before -notcontains $d) -and (Test-Path -LiteralPath $d)) { Record-Install 'consult' 'dir' $d; $made = $true } }
  # recorded only when this run made a skill folder: a different skill of that name, or one the student installed, keeps its settings
  if ($made -and -not $hadCfg) { Record-Install 'consult' 'dir' $cfg }
  if ($rc -eq 0) { Ok 'consult' 'installed; ask the AI assistant for a second opinion from the free model' }
  elseif ($rc -eq 3) { Warn 'consult' 'a different skill called consult is already there; it was left as it is' }
  elseif ($rc -eq 4) { Warn 'consult' 'installed, but its installer found no Python 3.9 or newer, which it runs on' }
  else { Fail 'consult' "could not be installed; see the lines above and $LogFile" }
}

# ---------- 5. R packages ------------------------------------------------------
function R-Verdict([string]$what, [string[]]$argv) {
  # Runs one of our R helpers and returns only what it printed (stdout), trimmed; R's warnings (stderr) go to the log.
  # The verdict (OK / FIXED / SKIP / FAIL) is the start of stdout: read together with stderr, a start-up warning came
  # first and a working pandoc was reported as FAIL (production 2026-12-03, Chinese Windows: "Rscript.exe : During
  # startup - Warning messages").
  $all = @(& Rscript @argv 2>&1)
  $err = @($all | Where-Object { $_ -is [Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
  $std = (@($all | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join "`n").Trim()
  Log "${what}: $std"
  if ($err.Count) { Log "${what}, R's warnings: $($err -join ' | ')" }
  if (-not $std) { $std = "R gave no answer (exit $LASTEXITCODE); see $LogFile" }
  $std
}
function Use-PlainRLib {
  # Accounts whose name has non-English letters: R's package folder sits under that name and pandoc cannot read it, so
  # R Markdown (RStudio's Knit) fails (d-b27948). lib/fix_rlib.R then puts a plain-letter folder of this account first
  # through ~/.Renviron (the old folder stays second). Runs before the R packages, so they go to the new folder.
  if (-not (Has-Part 'r') -or $DryRun -or -not (Have 'Rscript')) { return }
  $plain = ((& Rscript -e "cat(!grepl('[^ -~]', strsplit(Sys.getenv('R_LIBS_USER'), ';', fixed=TRUE)[[1]][1]))") 2>$null | Out-String).Trim()
  if ($plain -ne 'FALSE') { return }
  $own = [Environment]::GetEnvironmentVariable('R_LIBS_USER', 'User') -or [Environment]::GetEnvironmentVariable('R_LIBS_USER', 'Machine')
  $home2 = if ($own) { '' } else { Own-PlainHome 'r' }
  if (-not $own -and -not $home2) { Warn 'R packages' 'their folder name has non-English letters, where R Markdown cannot make reports, and no plain-letter folder could be made'; return }
  $argv = @((Join-Path $ScriptDir 'lib\fix_rlib.R'), ("$home2" -replace '\\', '/'))
  if ($own) { $argv += 'own' }
  $out = R-Verdict 'fix_rlib' $argv
  if ($out -match '^FIXED') { Record-Install 'r' 'renviron' 'R_LIBS_USER'; Ok 'R package folder' 'moved to a folder with plain letters (R Markdown cannot use one with non-English letters)' }
  elseif ($out -notmatch '^(OK|SKIP)') { Warn 'R package folder' $out.Trim() }
}
function Install-RPackages {
  Step '5/9  R packages for the course'
  if (-not (Has-Part 'r')) { Skip 'R packages'; return }
  if ($DryRun) { Say '  [dry-run] install missing course R packages into this account''s R library'; return }
  if (-not (Have 'Rscript')) { Fail 'R packages' 'R is not installed'; return }
  # with VS Code, its R add-on needs the languageserver R package (else it keeps asking to install it)
  $pkgs = if (Has-Part 'vscode') { "$RPackages languageserver" } else { $RPackages }
  # R_LIBS_USER can name several folders (';'); packages go to the first, as R itself does (Use-PlainRLib sets two)
  $listLib = "cat(rownames(installed.packages(lib.loc=strsplit(Sys.getenv('R_LIBS_USER'), ';', fixed=TRUE)[[1]][1])))"
  $before = @("$((& Rscript -e $listLib) 2>$null)" -split '\s+' | Where-Object { $_ })
  # R stops any download after 60 s by default: on slow Wi-Fi ggplot2 and stringi failed that way (VM 2026-12-04), and
  # statcheck, which needs ggplot2, with them. 15 minutes per file, and one more round for what still does not load.
  $expr = "options(timeout = max(900, getOption('timeout'))); lib <- strsplit(Sys.getenv('R_LIBS_USER'), ';', fixed=TRUE)[[1]][1]; dir.create(lib, recursive=TRUE, showWarnings=FALSE); .libPaths(c(lib,.libPaths())); pk <- strsplit('$pkgs',' ')[[1]]; for (round in 1:2) { miss <- pk[!vapply(pk, function(p) suppressWarnings(suppressMessages(requireNamespace(p, quietly=TRUE))), NA)]; if (length(miss)) install.packages(miss, lib=lib, repos='$($script:Cran)', type='binary') }"
  # a package counts as ready only when it loads (its folder can be there while a package it needs is missing)
  Run-Native 'Rscript' @('-e', "`"$expr`"") 3600 | Out-Null   # an hour: R allows 15 min per download, two rounds
  $missing = (& Rscript -e "pk <- strsplit('$pkgs',' ')[[1]]; miss <- pk[!vapply(pk, function(p) suppressWarnings(suppressMessages(requireNamespace(p, quietly=TRUE))), NA)]; cat(miss)") 2>$null
  foreach ($pk in @("$((& Rscript -e $listLib) 2>$null)" -split '\s+' | Where-Object { $_ })) { if ($before -notcontains $pk) { Record-Install 'r' 'rpkg' $pk } }
  if ($DryRun) { return }
  if ($missing) {
    # why each one does not load, in the log: "missing or not loading" alone left a production report unexplained
    # (2026-11-30: languageserver unpacked fine yet did not load, and nothing said why)
    $miss = @("$missing".Trim() -split '\s+' | Where-Object { $_ })
    $why = @{}
    foreach ($p in $miss) { $why[$p] = ((& Rscript -e "cat(tryCatch({ loadNamespace('$p'); 'loads now' }, error = function(e) conditionMessage(e)))") 2>&1 | Out-String).Trim() }
    Log ("R packages that do not load, and why:`n" + (($miss | ForEach-Object { "${_}: $($why[$_])" }) -join "`n"))
    # languageserver 0.3.22 (CRAN's build for R 4.5 and later) cannot load from a folder whose name has letters
    # outside English, such as a Chinese Windows account name: it sorts its own file paths in a way R refuses
    # ("Character encoding must be UTF-8, Latin-1 or bytes"). Installing again cannot help, so it is no setup
    # failure; the check's 'R in VS Code' row explains it (production report 2026-11-30, d-9805b8).
    if ($miss -contains 'languageserver' -and (LS-PathBug $why['languageserver'])) {
      Say '  languageserver is installed but cannot load from a folder with non-English letters (a bug in that package); VS Code''s R code help stays off, everything else works'
      $miss = @($miss | Where-Object { $_ -ne 'languageserver' })
      $pkgs = (@($pkgs -split ' ' | Where-Object { $_ -ne 'languageserver' })) -join ' '   # counted below only if it loads
    }
    $missing = $miss -join ' '
  }
  if (-not $missing) { Ok 'R packages' "$(($pkgs -split ' ').Count) packages ready" } else { Fail 'R packages' "missing or not loading: $missing" }
}
function LS-PathBug($why) { "$why" -match 'Character encoding must be UTF-8, Latin-1 or bytes' }
function Fix-Pandoc {
  # R must find a working pandoc to make reports. If the first pandoc on PATH is broken for this
  # account (e.g. a shortcut to another user's copy), R is pointed at Quarto's own pandoc instead.
  if ($DryRun -or -not (Have 'Rscript') -or -not (Have 'quarto')) { return }
  $qbin = Split-Path -Parent (Get-Command quarto).Source
  $out = R-Verdict 'fix_pandoc' @((Join-Path $ScriptDir 'lib\fix_pandoc.R'), $qbin)
  if ($out -match '^FIXED') { Ok 'Pandoc for R' 'a broken pandoc was in the way; R now uses Quarto''s own copy' }
  elseif ($out -match '^OK') { Ok 'Pandoc for R' 'works' }
  else { Fail 'Pandoc for R' $out.Trim() }
}

# ---------- 6. course folder + Python environment ----------------------------
function Py([string[]]$a) {
  $helper = Join-Path $ScriptDir 'lib\course_setup.py'
  $env:PYTHONUNBUFFERED = '1'; $env:PYTHONIOENCODING = 'utf-8'
  & uv run --no-project --python 3.12 --quiet python $helper @a --course $CourseDir | Out-Host
  return $LASTEXITCODE
}
function Setup-CourseFolder {
  Step "6/9  Course folder: $CourseDir"
  if (-not (Test-Path -LiteralPath $KitDir)) { Fail 'Course kit' 'folder course-kit is missing next to this script'; return }
  if ($DryRun) { Say "  [dry-run] copy course-kit to $CourseDir, create Python environment, write opencode.json"; return }
  if (-not (Test-Path -LiteralPath $CourseDir)) { Record-Install 'course' 'dir' $CourseDir }
  New-Item -ItemType Directory -Force -Path $CourseDir | Out-Null
  # what the pack installed last time, so an update can tell a student's own edit from an old course file
  $kitHashFile = Join-Path $CourseDir '.metascience\kit-hashes.json'
  $kitHashes = @{}
  if (Test-Path -LiteralPath $kitHashFile) { try { (Get-Content -Raw -LiteralPath $kitHashFile | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $kitHashes[$_.Name] = $_.Value } } catch {} }
  # a copy that failed (disk full, a folder or a file that cannot be written) is a failure, never an OK line: the file
  # is not there, or it is an old or a cut one
  $gone = @()
  $mine = @{}   # files kept as the student changed them
  Get-ChildItem -LiteralPath $KitDir -Recurse -File | ForEach-Object {
    $rel = $_.FullName.Substring($KitDir.Length + 1)
    $dest = Join-Path $CourseDir $rel
    $courseFile = ($rel -eq 'AGENTS.md') -or ($rel -eq 'pyproject.toml') -or $rel.StartsWith('check\') -or $rel.StartsWith('.opencode\plugins\')
    $newHash = (Get-FileHash -LiteralPath $_.FullName).Hash; $from = $_.FullName
    try {   # a file open in another program, or a full disk, stops this file only; the comparison below tells it
      if (-not (Test-Path -LiteralPath $dest)) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
        Copy-Item -LiteralPath $from -Destination $dest
      } else {
        $have = (Get-FileHash -LiteralPath $dest).Hash
        if ($have -ne $newHash) {
          if ($courseFile -or ($kitHashes.ContainsKey($rel) -and $kitHashes[$rel] -eq $have)) {
            # a course file, or a file the student never changed: replace it (course files keep a .bak)
            if ($courseFile) { Copy-Item -LiteralPath $dest -Destination "$dest.bak" -Force }
            Copy-Item -LiteralPath $from -Destination $dest -Force
          } else {
            Copy-Item -LiteralPath $from -Destination "$dest.new" -Force   # the student changed it: keep theirs
            $mine[$rel] = 1
            Say "  Kept your version of $rel; the new course version is saved next to it as $rel.new"
          }
        }
      }
    } catch { Log "could not copy ${rel}: $_" }
    # only a copy that worked is remembered: a file left old would look like the student's own change next time
    if ($mine.ContainsKey($rel) -or ((Test-Path -LiteralPath $dest) -and (Get-FileHash -LiteralPath $dest).Hash -eq $newHash)) { $kitHashes[$rel] = $newHash } else { $gone += $rel }
  }
  try { New-Item -ItemType Directory -Force -Path (Split-Path -Parent $kitHashFile) | Out-Null
        $kitHashes | ConvertTo-Json | Set-Content -LiteralPath $kitHashFile -Encoding UTF8 } catch {}
  if ($gone.Count) { Fail 'Course folder' "$($gone.Count) course file(s) could not be copied to $CourseDir (first: $($gone[0]))" } else { Ok 'Course folder' $CourseDir }
  if (-not (Have 'uv')) { Fail 'Python environment' 'uv is not installed'; return }
  if (-not (Has-Part 'python')) { Skip 'Python course packages' }
  else {
  for ($try = 1; $try -le 3; $try++) {   # a dropped download is resumed from uv's cache on the next try
    $code = Run-Native 'uv' @('sync', '--directory', "`"$CourseDir`"", '--python', '3.12') 1800
    if ($code -eq 0) { break }
    Log "uv sync try $try failed (exit $code)"; Start-Sleep -Seconds 10
  }
  if ($code -eq 0) { Ok 'Python environment' 'Python 3.12 + course packages' } else { Fail 'Python environment' "uv sync failed; see $LogFile" }
  # pymupdf needs MSVCP140.dll, which Python does not bring and a fresh Windows lacks (VM 2026-11-09: "DLL load failed
  # while importing _extra"). msvc-runtime puts it in the .venv folder, where Windows does not look when Python loads
  # pymupdf; it is found only next to pymupdf's own files.
  $venv = Join-Path $CourseDir '.venv'; $pm = Join-Path $venv 'Lib\site-packages\pymupdf'; $dll = Join-Path $venv 'msvcp140.dll'
  if ((Test-Path -LiteralPath $pm) -and (Test-Path -LiteralPath $dll) -and -not (Test-Path -LiteralPath (Join-Path $pm 'msvcp140.dll'))) {
    try { Copy-Item -LiteralPath $dll -Destination $pm -ErrorAction Stop; Log 'copied msvcp140.dll next to pymupdf' } catch { Log "msvcp140 copy failed: $_" }
  }
  }
  if ((Py @('config')) -eq 0) { Ok 'OpenCode settings' 'free model as default, 6 MCP tools (off until you switch one on)' } else { Fail 'OpenCode settings' 'could not write opencode.json' }
}

function Run-Check {
  Step '8/9  Real-task check (uses every installed tool)'
  if (-not (Have 'uv')) { Fail 'uv' 'not installed, cannot run the check'; return }
  $a = @('check', '--log', $LogFile, '--parts', $(if ($script:Parts.Count) { $script:Parts -join ',' } else { 'none' })); if ($SkipAI) { $a += '--skip-ai' }
  $rc = Py $a
  # A Windows crash code (negative, e.g. 0xC000070A seen once on a fresh VM; the re-run passed) is Python itself
  # failing, not a failed check: run the check once more, and log the code (d-8fb1bf)
  if ($rc -lt 0) {
    Warn 'Check' ("Python stopped unexpectedly (code 0x{0:X8}); running the check once more" -f $rc)
    $rc = Py $a
  }
  if ($rc -ne 0) { $script:Failed++ }
}

# ---------- AI setup helper ------------------------------------------------------
function Free-Model {
  # the free model for the helper: the course helper's pick (lib\course_setup.py free-model prints one id, or nothing)
  $helper = Join-Path $ScriptDir 'lib\course_setup.py'
  $m = $null; $rc = -1
  if (Have 'uv') {
    Say '  Looking for a free AI model that answers (up to a few minutes) ...'
    $env:PYTHONIOENCODING = 'utf-8'
    $m = @((& uv run --no-project --python 3.12 --quiet python $helper free-model --course $CourseDir) 2>$null |
           ForEach-Object { "$_".Trim() } | Where-Object { $_ -match '^opencode/[A-Za-z0-9._-]+$' }) | Select-Object -Last 1
    $rc = $LASTEXITCODE
  }
  if ($m) { return $m }
  if ($rc -eq 1) { Log 'no free model answered the test; OpenCode chooses its own'; return $null }   # tested: none answered
  # no uv, or a helper without that command: the first free OpenCode model, except those that do not answer in the
  # EU and those OpenCode withdrew (both lists in lib\free-ai.json; glm-5.3-flash-free also when the file is missing),
  # each by its whole name (d-11df3c)
  $skip = @('glm-5.3-flash-free')
  $doc = $null
  try {
    $doc = Get-Content -LiteralPath (Join-Path $ScriptDir 'lib\free-ai.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $skip += @($doc.opencode_free_eu_unavailable) + @($doc.opencode_free_withdrawn)
  } catch {}
  $models = @((& opencode models --standalone) 2>$null | ForEach-Object { "$_".Trim() })
  $m = $models | Where-Object { $_ -like 'opencode/*-free' -and $skip -notcontains $_.Substring(9) } | Select-Object -First 1
  # OpenCode 2.7.0 refuses the list on a busy computer: then the course's own first choice
  if (-not $m -and $doc) {
    $first = @($doc.opencode_free) | Where-Object { $_ -and $skip -notcontains $_ } | Select-Object -First 1
    if ($first) { $m = "opencode/$first" }
  }
  return $m
}
function Start-Doctor {
  # When something failed, OpenCode itself (free model) reads the log and guides the student.
  # It runs fix commands by itself; deleting files and admin commands are denied (class 2026-11-09: the Allow prompt froze the keyboard).
  Step 'AI setup helper'
  if (-not (Have 'opencode')) { Say '  The AI helper needs OpenCode, which is not installed yet. Run the setup again, or show the teacher the log.'; return }
  $help = Join-Path $env:USERPROFILE 'MetaScience-help'
  New-Item -ItemType Directory -Force -Path $help | Out-Null
  Copy-Item -LiteralPath (Join-Path $ScriptDir 'doctor\AGENTS.md') -Destination (Join-Path $help 'AGENTS.md') -Force
  # the log to diagnose: this run's log, or (with -Fix alone) the newest earlier setup log
  $src = $LogFile
  if ($Fix -and $script:Failed -eq 0) {
    $prev = Get-ChildItem -Path (Join-Path $env:TEMP 'metascience-setup-*.log') -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -ne $LogFile } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($prev) { $src = $prev.FullName }
  }
  Copy-Item -LiteralPath $src -Destination (Join-Path $help 'setup-log.txt') -Force
  $rep = Join-Path $CourseDir 'setup-report.txt'
  if (Test-Path -LiteralPath $rep) { Copy-Item -LiteralPath $rep -Destination (Join-Path $help 'setup-report.txt') -Force }
  $ps = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $ScriptDir 'setup-windows.ps1')`""
  $info = @(
    "Computer: Windows, $env:PROCESSOR_ARCHITECTURE, user account $env:USERNAME"
    "Setup scripts folder: $ScriptDir"
    "Course folder: $CourseDir"
    "Log being diagnosed: $src"
    ''
    'Re-run the whole setup (safe; skips what works; can take up to 30 minutes, use a long timeout):'
    "  $ps -Yes"
    'Re-run only the final check (up to 10 minutes):'
    "  $ps -Check -Yes"
    'Both write a new log to %TEMP%\metascience-setup-<date>.log and a new report to the course folder.'
  )
  Set-Content -LiteralPath (Join-Path $help 'SETUP-INFO.txt') -Value $info -Encoding UTF8
  $model = Free-Model
  # OpenCode's own providers that list paid models (the same list as lib/course_setup.py GUARDED_PROVIDERS: OpenRouter,
  # Groq, Google, NVIDIA, Requesty, Z.ai, Cloudflare and Blablador, with the providers that read the same keys) are switched off
  # here as in the course folder (money guard): a key, environment variable or sign-in the student saved could otherwise
  # let the helper pick a paid model. GitHub Copilot too: it would use (and show) a Codespace's GITHUB_TOKEN (d-464503).
  # The helper uses only OpenCode's free models; "disabled_providers" hides the paid ones from its model list as well
  # (d-d6c1f0), and "enabled_providers" allows OpenCode's own free models only, so no other provider (Anthropic,
  # OpenAI, ...) from a student's own key shows either (d-5ac597). OpenCode before 1.19 refuses these settings.
  $ocv = OpenCode-ExeVersion 'opencode'
  $guarded = @('openrouter', 'groq', 'google', 'nvidia', 'requesty', 'zai', 'zai-coding-plan', 'zhipuai', 'zhipuai-coding-plan', 'cloudflare-workers-ai', 'cloudflare-ai-gateway', 'kilo', 'blablador')
  $guard = if ($ocv -and ([version]$ocv -lt [version]'1.19.0')) { '' } else { ', "policies": [ ' + (($guarded | ForEach-Object { "{ `"action`": `"provider.use`", `"resource`": `"$_`", `"effect`": `"deny`" }" }) -join ', ') + ' ], "disabled_providers": [ ' + ((@('github-copilot') + $guarded | ForEach-Object { "`"$_`"" }) -join ', ') + ' ], "enabled_providers": [ "opencode" ]' }
  $cfg = '{ "$schema": "https://opencode.ai/config.json", "share": "disabled", ' +
         '"permission": { "edit": "allow", "webfetch": "allow", "external_directory": "allow", "bash": { "*": "allow", "rm *": "deny", "*rm -rf*": "deny", "sudo *": "deny", "chmod *": "deny", "chown *": "deny", "dd *": "deny", "mkfs*": "deny", "diskutil *": "deny", "Remove-Item*": "deny", "del *": "deny", "rd *": "deny", "rmdir *": "deny", "format *": "deny", "reg *": "deny", "Set-ExecutionPolicy*": "deny" } }' + $guard + $(if ($model) { ", `"model`": `"$model`"" } else { '' }) + ' }'
  [IO.File]::WriteAllText((Join-Path $help 'opencode.json'), $cfg, (New-Object Text.UTF8Encoding($false)))
  Say ''
  Say '  The AI helper starts now. It is given the setup log; it can also read other files of your account when a fix needs them.'
  Say '  It runs its fix commands by itself and explains each one. The usual delete and admin commands are blocked,'
  Say '  but that is not a complete protection: stop it if it does something you do not want.'
  Say '  To stop the helper: type /exit and press Enter (or press Ctrl+C twice).'
  if (-not $Yes) { Read-Host '  Press Enter to start' | Out-Null }
  & opencode $help --prompt 'Please read AGENTS.md, SETUP-INFO.txt, setup-report.txt and setup-log.txt in this folder. Then explain in simple words what went wrong in my course setup, and help me fix it step by step.'
  Say "Helper notes (if any) are in $help"
}

function Remove-BackgroundJobs {
  # Owner directive 2026-11-24: nothing of this setup runs on its own. Setups before 2026-11-24 added a daily task
  # ($UpdateTask) that started powershell.exe; Windows 11 shows that as a terminal window (measured 2026-11-23: a
  # task with -WindowStyle Hidden still opened a Windows Terminal window), open for the whole update run. Every run of
  # this setup (any mode) and every uninstall removes it, with the leftovers of an update that was cut off.
  # A running task may delete itself (measured 2026-11-23); the run that is going on finishes normally.
  if ($env:MS_TEST_NO_JOBS) { Log 'background jobs: not touched (MS_TEST_NO_JOBS)'; return }
  function Task-There { $null = & schtasks.exe /query /tn $UpdateTask 2>&1; return ($LASTEXITCODE -eq 0) }   # also in a dry run
  $q = Task-There
  if ($DryRun) { if ($q) { Say "  [dry-run] remove the old daily update task '$UpdateTask'" }; return }
  # the removal runs even when the query found nothing: a query that failed (no permission, a busy Task Scheduler) is
  # no proof that there is no task (Sol review 2026-11-24). An old updater the task already started is left to finish:
  # stopping it halfway through copying files would break the pack; the setup it starts now only removes the task.
  $code = Run-Native 'schtasks.exe' @('/delete', '/tn', "`"$UpdateTask`"", '/f') 120
  if (Task-There) { Warn 'Old daily update task' "could not remove it (schtasks exit $code). Remove it by hand: Start > Task Scheduler > '$UpdateTask' > Delete" }
  elseif ($q -or $code -eq 0) { Ok 'Old daily update task' 'removed (nothing of this setup runs on its own any more)' }
  else { Log 'no daily update task' }
  if ($DryRun) { return }
  foreach ($f in @((Join-Path $env:TEMP 'metascience-update-task.xml'))) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
  # a staging copy left by an update that was cut off (never while an updater is working on it)
  $stage = "$($PackDir.TrimEnd('\')).staging"
  if ((Test-Path -LiteralPath $stage) -and -not $FromUpdate -and ((Get-Item -LiteralPath $stage).LastWriteTime -lt (Get-Date).AddHours(-3))) {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue; Log "removed a leftover $stage"
  }
}

function Install-Pack {
  # Keep an installed copy of this pack in the account's own folder, so the student can update it by hand later
  # (install-windows.cmd -Update). Nothing is scheduled: updates never start on their own.
  Step '7/9  Updates for this pack'
  if ($DryRun) { Say "  [dry-run] copy the pack to $PackDir"; return }
  $src = (Resolve-Path -LiteralPath $ScriptDir).Path.TrimEnd('\')
  if ($src -ne $PackDir.TrimEnd('\')) {
    try {
      New-Item -ItemType Directory -Force -Path $PackDir | Out-Null
      foreach ($i in $PackItems) {
        $from = Join-Path $src $i
        if (Test-Path -LiteralPath $from) { Copy-Item -LiteralPath $from -Destination $PackDir -Recurse -Force }
      }
      Record-Install 'core' 'pack' $PackDir
      Ok 'Pack copy' $PackDir
    } catch { Warn 'Pack copy' "could not copy the pack to $PackDir ($($_.Exception.Message)); updates will not work"; return }
  }
  if (-not (Test-Path -LiteralPath (Join-Path $PackDir 'update\update.ps1'))) { Warn 'Updates' 'this copy of the pack has no updater'; return }
  Ok 'Updates' 'by hand only, nothing runs in the background: install-windows.cmd -Update'
}

# The file to show the teacher: the report of the check (step 8), or the log when setup stopped before the check
function Report-File { $r = Join-Path $CourseDir 'setup-report.txt'; if (Test-Path -LiteralPath $r) { return $r }; return $LogFile }
function Summary {
  Step '9/9  Summary'
  if ($DryRun) { Write-Host 'Dry run finished: the lines above show what a real run would do.' -ForegroundColor Yellow }
  elseif ($script:Failed -eq 0) {
    if (@($script:Rows | Where-Object { $_[0] -eq 'WARN' }).Count) { Write-Host 'All done. Nothing failed, but some steps gave a warning (see the WARN lines above).' -ForegroundColor Green }
    else { Write-Host 'All done. Everything works.' -ForegroundColor Green }
  }
  else {
    Write-Host 'Something needs attention (see the FAIL lines above). Run the setup again first; it repairs most problems.' -ForegroundColor Red
    Say "If it still fails, show the teacher: $(Report-File)"
  }
  Say "Full log: $LogFile"
  Say "Next: open OpenCode from the Start menu, choose the folder $CourseDir, and follow the guide."
  if (Has-Part 'vscode') { Say "  In VS Code: File > Open Folder > $CourseDir, open a file, then click the OpenCode button at its top right." }
}

# ---------- reporting to the teacher's log box ------------------------------------
# One address for both messages; tests point it at a local copy (MS_LOG_URL) and mark themselves (MS_LOG_ENV=local).
$LogBox = if ($env:MS_LOG_URL) { $env:MS_LOG_URL.TrimEnd('/') } else { 'https://freeaisetup-logs.giladfel.workers.dev' }
function LogBox-Headers { $h = @{ 'x-freeaisetup' = '1' }; if ($env:MS_LOG_ENV) { $h['x-freeaisetup-env'] = $env:MS_LOG_ENV }; return $h }
function Send-Log {
  # With the student's yes: send the log to the teacher's private log box (write-only address, kept 180 days).
  try {
    $rep = Join-Path $CourseDir 'setup-report.txt'
    $txt = "== setup-report.txt ==`n" + $(if (Test-Path -LiteralPath $rep) { [IO.File]::ReadAllText($rep) } else { '' }) +
           "`n== setup log ==`n" + [IO.File]::ReadAllText($LogFile)
    $txt = Scrub-Text $txt
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $url = "$LogBox/upload?platform=windows&version=$SetupVersion&result=failed"
    $r = Invoke-WebRequest -Uri $url -Method Post -UseBasicParsing -TimeoutSec 60 -Headers (LogBox-Headers) `
         -ContentType 'text/plain; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($txt))
    $id = ([string]$r.Content).Trim()
    if ($id) { Write-Host '  Sent. ' -ForegroundColor Green -NoNewline; Say "Your code is $id. Tell your teacher this code."; return }
  } catch { Log "upload failed: $($_.Exception.Message)" }
  Say "  Could not send it (no internet, or the class log box is full for today). Show your teacher this file instead: $(Report-File)"
}
function Scrub-Text($t) {   # names out of anything sent: the whole report (Send-Log) and each result line (Scrub)
  # Production 2026-11-30: a 3-letter Chinese user name stayed in an uploaded report three ways: a name under 4 letters
  # was never removed, the report upload skipped the folder rules below, and a settings file wrote it escaped
  # (C:/Users/\u6bb5...). A name with a letter outside English is removed from 2 letters on (such a short run of those
  # letters is no ordinary English word); an English one from 4 (shorter would hit ordinary words).
  $t = "$t" -replace [regex]::Escape($env:USERPROFILE), '~'
  $t = $t -replace [regex]::Escape(($env:USERPROFILE -replace '\\', '/')), '~'
  $t = $t -replace [regex]::Escape(($env:USERPROFILE -replace '\\', '\\')), '~'   # JSON's doubled backslashes (a profile outside C:\Users)
  foreach ($w in @($env:USERNAME, $env:COMPUTERNAME)) {
    if (-not $w) { continue }
    $wide = $w -match '[^\x00-\x7F]'
    if ($w.Length -ge 4 -or ($wide -and $w.Length -ge 2)) {
      $t = $t -replace [regex]::Escape($w), '<name>'
      if ($wide) { $t = $t -replace [regex]::Escape((-join ($w.ToCharArray() | ForEach-Object { '\u{0:x4}' -f [int]$_ }))), '<name>' }
    }
  }
  # also a login inside an address (a proxy's user:password@), any e-mail address, and another account's
  # folder (Sol review 2026-11-24; the same in install.ps1, setup-mac.sh scrub and install.sh)
  $t = $t -replace '://[^/\s:@]+(:[^/\s@]*)?@', '://<login>@'
  $t = $t -replace '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '<e-mail>'
  $t = $t -replace '(?i)/accounts/[0-9a-f]{32}', '/accounts/<account>'   # a Cloudflare account ID (d-97f294)
  $t = $t -replace '(?i)\b([A-Z]:\\Users\\)(?:[^\\\s''"<>:]+(?: [^\\\s''"<>:]+){0,3}(?=\\)|[^\\\s''"]+)', '$1<name>'
  $t = $t -replace '(?i)\b([A-Z]:\\\\Users\\\\)(?:[^\\\s''"<>:]+(?: [^\\\s''"<>:]+){0,3}(?=\\\\)|[^\\\s''"]+)', '$1<name>'
  $t = $t -replace '/(Users|home)/(?:[^/\s''"<>:]+(?: [^/\s''"<>:]+){0,3}(?=/)|[^/\s''"]+)', '/$1/<name>'
  return $t
}
function Scrub($t) {   # one result line: names out, at most 200 characters
  $t = Scrub-Text $t
  if ($t.Length -gt 200) { $t = $t.Substring(0, 200) }
  return $t
}
function Send-Result($stage) {
  # Owner request 2026-11-23/24: one anonymous message at the end of every full setup run, success or not, for the
  # weekly digest: platform, Windows version and edition, processor type, pack version, the parts chosen, how long
  # it took, the names of the steps that worked, and the name and short reason of each step that failed or warned (user name, computer name and home
  # folder removed). No name, no e-mail, no files, no log, no ID that links two runs. MS_NO_COUNT=1 switches it off.
  if ($env:MS_NO_COUNT -or $DryRun -or $script:ResultSent) { Remove-Item -LiteralPath ([IO.Path]::ChangeExtension($LogFile, '.check.tsv')) -Force -ErrorAction SilentlyContinue; return }
  $script:ResultSent = $true
  try {
    $nt = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $build = [Environment]::OSVersion.Version.Build
    $ed = try { (Get-ItemProperty -LiteralPath $nt -Name EditionID -ErrorAction Stop).EditionID } catch { '' }
    $os = "Windows $(if ($build -ge 22000) { '11' } else { '10' }) $ed $build" -replace '\s+', ' '
    $issues = New-Object System.Collections.ArrayList
    foreach ($r in $script:Rows) { if ($r[0] -in 'FAIL', 'WARN' -and $issues.Count -lt 40) { [void]$issues.Add(@($r[0], $r[1], (Scrub $r[2]), 'setup')) } }
    # the names of the steps that worked (only the names; the log box keeps only which parts they prove, d-c6d7f3)
    $oks = New-Object System.Collections.ArrayList
    foreach ($r in $script:Rows) { if ($r[0] -eq 'OK' -and -not $oks.Contains((Scrub $r[1])) -and $oks.Count -lt 80) { [void]$oks.Add((Scrub $r[1])) } }
    $ct = [IO.Path]::ChangeExtension($LogFile, '.check.tsv')   # the check's rows (lib/course_setup.py)
    if (Test-Path -LiteralPath $ct) {
      foreach ($line in @(Get-Content -LiteralPath $ct -Encoding UTF8)) {
        $r = "$line" -split "`t", 3
        if ($r.Count -ge 2 -and $r[0] -in 'FAIL', 'WARN' -and $issues.Count -lt 60) { [void]$issues.Add(@($r[0], $r[1], (Scrub $(if ($r.Count -ge 3) { $r[2] } else { '' })), 'check')) }
        elseif ($r.Count -ge 2 -and $r[0] -eq 'OK' -and -not $oks.Contains((Scrub $r[1])) -and $oks.Count -lt 80) { [void]$oks.Add((Scrub $r[1])) }
      }
      Remove-Item -LiteralPath $ct -Force -ErrorAction SilentlyContinue
    }
    $outcome = if ($stage -eq 'stopped') { 'stopped' } elseif ($script:Failed -eq 0) { 'ok' } else { 'failed' }
    $body = @{ v = 1; platform = 'windows'; version = $SetupVersion; os = $os; arch = "$env:PROCESSOR_ARCHITECTURE"
               outcome = $outcome; stage = $stage; mode = $script:RunMode; parts = ($script:Parts -join ',')
               minutes = [int][Math]::Round(((Get-Date) - $script:RunStart).TotalMinutes); issues = @($issues); oks = @($oks) } | ConvertTo-Json -Depth 4 -Compress
    $null = Invoke-WebRequest -Uri "$LogBox/result" -Method Post -UseBasicParsing -TimeoutSec 20 -Headers (LogBox-Headers) `
            -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body))
    Log "result sent (anonymous): $body"
  } catch { Log "result not sent: $($_.Exception.Message)" }   # never matters to the student
}
function Offer-Help {
  # Every failing run ends here, however it stopped: a check that failed, a stop in step 1, or an unexpected error.
  if ($script:Failed -eq 0 -or $DryRun -or $Yes -or $FromUpdate) { return }
  Say ''
  $a = Read-Host '  Send this setup report to your teacher, so they can see what went wrong? It holds the setup log, no course work; your user name and logins inside addresses are removed. Enter = yes, anything else = no. [Y/n]'
  if ($a -match '^\s*(y|yes)?\s*$') { Send-Log }   # only Enter or a typed yes sends; anything else (No, nope, a slip) does not
  $a = Read-Host 'Some steps failed. Start the AI setup helper? It reads the setup log and fixes what it can, explaining each step. [Y/n]'
  if ($a -match '^\s*(y|yes)?\s*$') { Start-Doctor }
}

# ---------- main ---------------------------------------------------------------
Say "MetaScience course setup $SetupVersion  (Windows, $env:PROCESSOR_ARCHITECTURE)  log: $LogFile"
if ($DryRun) { Write-Host 'DRY RUN: nothing will be changed.' -ForegroundColor Yellow }
# first: the daily task of older setups goes, whatever this run was started for (before any other change)
Remove-BackgroundJobs
# An updater from before 2026-11-24, started by that daily task, has just copied this version in and runs it hidden
# (-FromUpdate without MS_UPDATE_BY_HAND, which the new updater sets). That last background run only removes the
# task: installing tools in an invisible window is what students saw as a terminal "running something". The tools
# come up to date the next time the student runs the setup or -Update themselves (the pack remembers that this
# version is not applied yet: applied-version.txt).
if ($FromUpdate -and -not $env:MS_UPDATE_BY_HAND) {
  Say "Pack $SetupVersion copied in by an older updater. Nothing more runs now; to finish the update, start install-windows.cmd -Update (or run the setup again)."
  exit 0
}
$script:RunMode = if ($FromUpdate) { 'update' } elseif (Test-Path -LiteralPath (Join-Path $StateDir 'installed.tsv')) { 'rerun' } else { 'first' }
# The uninstall goes first: the lines below may add OpenCode's folder to the PATH and record it, and that record then
# kept the setup's own folder from going (test 2026-12-24)
if ($Uninstall) {
  # The uninstaller removes this pack folder, and Windows cannot delete a folder that a program is working in or
  # running from (tested 2026-11-12: "it is in use"). So a copy runs from the temp folder, working there.
  $unCopy = Join-Path $env:TEMP 'metascience-uninstall.ps1'
  Copy-Item -LiteralPath (Join-Path $ScriptDir 'lib\uninstall-windows.ps1') -Destination $unCopy -Force
  Set-Location -LiteralPath $env:TEMP; [Environment]::CurrentDirectory = $env:TEMP
  $un = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $unCopy)
  if ($Components) { $un += @('-Parts', $Components) }; if ($Yes) { $un += '-Yes' }; if ($DryRun) { $un += '-DryRun' }; if ($RemoveCourse) { $un += '-RemoveCourse' }
  if ($env:MS_FROM_CMD) {   # started by install-windows.cmd, which runs from the pack folder: the pack goes once it has ended
    try { $cmdPid = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID" -ErrorAction Stop).ParentProcessId; if ($cmdPid) { $un += @('-WaitPid', "$cmdPid") } } catch { Log "parent process unknown: $_" }
  }
  & powershell.exe @un; exit $LASTEXITCODE
}
Repair-UserPath
Refresh-Path
Add-UserPath (Join-Path $env:LOCALAPPDATA 'Programs\opencode-cli')   # OpenCode 1.x of setups before 2026-11-30, until this run replaces it
Add-UserPath (OpenCode-BinDir)                                        # then OpenCode 2.x, first in this window's PATH
if ($Fix) { Start-Doctor; exit 0 }
$updaterHere = Join-Path $PackDir 'update\update.ps1'
if (-not (Test-Path -LiteralPath $updaterHere)) { $updaterHere = Join-Path $ScriptDir 'update\update.ps1' }
if ($Update -or $Rollback) { $env:MS_UPDATE_BY_HAND = '1' }   # the setup an updater (even one from before 2026-11-24) starts now is the student's own run
if ($Update)   { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $updaterHere; exit $LASTEXITCODE }
if ($Rollback) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $updaterHere -Rollback; exit $LASTEXITCODE }
try {
  if ($env:MS_TEST_CRASH -eq 'main') { throw 'test crash (MS_TEST_CRASH)' }   # test hook: proves a crash still reaches the offer
  if ($Check) { Load-Parts; Run-Check; Summary }
  elseif ($Keys) { Load-Parts; Step 'Optional: free AI keys'; Py @('keys') | Out-Null; Run-Check; Summary }
  else {
    # A stop in step 1 (old Windows, full disk, no internet, no winget) skips the installs but still ends with the
    # summary and the offer to send the report (it used to exit here, so the teacher never heard of it).
    $script:SideBefore = @(Side-Dirs | Where-Object { Test-Path -LiteralPath $_ })
    Choose-Parts
    if (Precheck) {
      Record-Side 'before'
      Install-Tools; Install-OpenCode; Install-Extras; Use-PlainRLib; Install-RPackages; Fix-Pandoc; Setup-CourseFolder; Install-ArticleFinder; Install-Consult
      if (-not $FromUpdate) { Install-Pack }
      if (-not $DryRun -and -not $FromUpdate) {
        if (-not $Yes) {
          $a = Read-Host 'Connect a free OpenRouter account as a backup for the AI (about 2 minutes, opens your browser)? You can also do it later with install-windows.cmd -Keys [y/N]'
          if ($a -match '^(y|yes)$') { Py @('keys') | Out-Null }
        }
        Run-Check
        Record-Side 'after'
      }
      if (-not $DryRun -and $script:Failed -eq 0) {   # the pack's tools match this version (the updater reads it)
        try { New-Item -ItemType Directory -Force -Path $StateDir | Out-Null; Set-Content -LiteralPath (Join-Path $StateDir 'applied-version.txt') -Value $SetupVersion -Encoding ASCII } catch { Log "applied-version not saved: $_" }
      }
      $script:Reached = 'done'
    } else { $script:Reached = 'precheck' }
    Summary
  }
} catch {
  # an unexpected error: record it like a failed step, so the student is offered the report and the helper
  Fail 'Setup stopped' "an unexpected error: $($_.Exception.Message)"; $script:Reached = 'crash'
  Log ($_ | Out-String); Log $_.ScriptStackTrace
  try { Summary } catch {}
}
if (-not ($Check -or $Keys)) { Send-Result $(if ($script:Reached) { $script:Reached } else { 'install' }) }
Offer-Help
if ($script:Failed -eq 0) { exit 0 } else { exit 1 }
