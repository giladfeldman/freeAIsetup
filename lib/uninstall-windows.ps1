# =============================================================================
#  Meta-science course: remove some or all of what the setup installed (Windows)
#  Removes ONLY what the setup itself recorded installing (installed.tsv, written by setup-windows.ps1 since
#  2026-11-12). Software that was on this computer before the setup is not in that record and is never touched.
#  Your course folder is kept unless you type DELETE when asked (or pass -RemoveCourse).
#
#  Start it with:  powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\MetaScience\pack\setup-windows.ps1" -Uninstall
#  (setup-windows.ps1 runs a copy of this file from the temp folder, because Windows cannot delete the pack folder
#  while a program runs from it). Options: [-Components rstudio,quarto|all] [-Yes] [-DryRun] [-RemoveCourse]
#  (-Parts is the same as -Components, in both places: before 2026-11-13 the setup ignored -Parts)
#  Parts: rstudio, r, quarto, node, vscode, web, codex, claude, articles, vibe, consult, ai (the AI assistant, Git, uv, this pack and the daily update check of older setups), all.
# =============================================================================
param(
  [Alias('Components')][string]$Parts = '',   # what to remove without asking for the list (all = everything except the course folder)
  [switch]$Yes,          # do not ask (needs -Parts)
  [switch]$DryRun,       # show what would be removed, change nothing
  [switch]$RemoveCourse, # also delete the course folder (only together with -Yes; otherwise you are asked)
  [int]$WaitPid = 0      # started through install-windows.cmd: that cmd runs from the pack folder, so the pack goes after it ends
)
$ErrorActionPreference = 'Continue'
$StateDir  = if ($env:MS_STATE_DIR) { $env:MS_STATE_DIR } else { Join-Path $env:LOCALAPPDATA 'MetaScience' }
$Record    = Join-Path $StateDir 'installed.tsv'
$PackDir   = Join-Path $StateDir 'pack'          # setup-windows.ps1: %LOCALAPPDATA%\MetaScience\pack
$UpdateTask = 'MetaScience pack update'
$LogFile   = Join-Path $env:TEMP ("metascience-uninstall-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$Fake      = [bool]$env:MS_TEST_FAKE_UNINSTALL   # tests: other programs' uninstallers are only named, never run
$Groups = [ordered]@{
  rstudio = 'RStudio'
  r       = 'R and the course R packages'
  quarto  = 'Quarto'
  node    = 'Node.js'
  vscode  = 'VS Code and the add-ons the setup added to it (OpenCode, Python)'
  web     = 'Website tools (GitHub CLI, Vercel, Neon, Railway) and their sign-ins'
  codex   = 'Codex and its sign-in'
  claude  = 'Claude Code and its sign-in'
  articles = 'article-finder (the AI skill) and its settings (your ArticleLibrary folder of articles is kept)'
  vibe     = 'Mistral Vibe and its settings'
  consult  = 'consult (the AI skill) and its settings and consent records'
  core    = 'The AI assistant and the setup''s own tools (OpenCode, Git, uv, this course pack, and the daily update check of older setups)'
}

function Log($t) { try { Add-Content -LiteralPath $LogFile -Value $t -Encoding UTF8 } catch {} }
function Say($t) { Write-Host $t; Log $t }
function Ok($i, $d = '')   { Write-Host '  OK    ' -ForegroundColor Green -NoNewline; Write-Host "$i  $d"; Log "OK $i $d" }
function Fail($i, $d = '') { Write-Host '  FAIL  ' -ForegroundColor Red -NoNewline; Write-Host "$i  $d"; Log "FAIL  $i  $d"; $script:Failed++ }
$script:Failed = 0

function Remove-Later($path) {
  # A folder in use (a window still works in it) cannot be deleted now, and the pack folder must outlive the
  # install-windows.cmd that started this (cmd reads its own file as it goes). A small hidden helper waits for that
  # cmd to end, then deletes the folder as soon as it is free: it tries every 5 seconds, for up to 30 minutes.
  $p = $path.Replace("'", "''")
  $wait = if ($WaitPid -gt 0) { "Wait-Process -Id $WaitPid -Timeout 1800 -ErrorAction SilentlyContinue; " } else { '' }
  $cmd = $wait + "for (`$i = 0; `$i -lt 360; `$i++) { try { Remove-Item -LiteralPath '$p' -Recurse -Force -ErrorAction Stop; break } catch { if (-not (Test-Path -LiteralPath '$p')) { break }; Start-Sleep -Seconds 5 } }"
  try { Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-Command', "`"$cmd`"") -WorkingDirectory $env:TEMP -WindowStyle Hidden | Out-Null; Log "removal later: $path"; return $true }
  catch { Log "could not start the later removal of $path : $_"; return $false }
}
function Is-Link($path) {   # a junction or folder link, also one whose target is gone (Test-Path says $false for those)
  try { return ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -ne 0 } catch { return $false }
}
function Remove-Folder($path) {   # $true when gone now or as soon as it is free
  if (Is-Link $path) {   # a link (the setup's plain-letter alias for Quarto): remove the link only, never what it points at
    try { [IO.Directory]::Delete($path); return $true } catch { Log "remove link $path : $($_.Exception.Message)"; return $false }
  }
  if (-not (Test-Path -LiteralPath $path)) { return $true }
  if ($WaitPid -gt 0 -and ($path.TrimEnd('\') -eq $PackDir.TrimEnd('\') -or $path.TrimEnd('\') -eq $StateDir.TrimEnd('\'))) {
    if (Remove-Later $path) { $script:Later += $path; return $true }
  }
  try { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop; return $true }
  catch {
    Log "remove $path : $($_.Exception.Message)"
    if ($_.Exception.Message -match 'in use|being used|another process' -and (Remove-Later $path)) { $script:Later += $path; return $true }
    return $false
  }
}
$script:Later = @()
function Refusal($kind, $target) {
  # A record line is trusted only when it can be one of the setup's own: the file can be damaged or changed, and what it
  # names is deleted or given to another program. Returns why a line is not used, '' when it is fine.
  $t = "$target".Replace('/', $(if ($kind -in 'dir', 'file', 'inno', 'pack') { '\' } else { '/' }))
  switch ($kind) {
    'rpkg'     { if ($t -notmatch '^[A-Za-z][A-Za-z0-9.]*$') { return 'not an R package name' }; return '' }
    'vsext'    { if ($t -notmatch '^[A-Za-z0-9][A-Za-z0-9-]*\.[A-Za-z0-9][A-Za-z0-9._-]*$') { return 'not an add-on name' }; return '' }
    'winget'   { if ($t -notmatch '^[A-Za-z0-9][A-Za-z0-9.+_-]*$') { return 'not a program name' }; return '' }
    'app'      { if ($t -notmatch '^[A-Za-z0-9][A-Za-z0-9 .+_-]{4,}\*?$') { return 'not a program name' }; return '' }
    'env'      { if ($t -notmatch '^(TEMP|TMP)=') { return 'not a setting the setup changes' }; return '' }
    'task'     { if ($t -ne $UpdateTask) { return 'not a task of the setup' }; return '' }
    { $_ -in 'uvdata', 'renviron', 'path', 'pathdir' } { return '' }   # nothing is deleted by these names, or only an empty folder
    { $_ -in 'dir', 'file', 'inno', 'pack' } { break }
    default    { return 'this uninstaller does not know this kind of entry' }
  }
  if ($t -notmatch '^[A-Za-z]:\\' -or $t -match '[*?"<>|]') { return 'not a full path' }
  if ($t -match '\\\.{1,2}(\\|$)') { return 'not a plain path' }
  $n = $t.TrimEnd('\').ToLowerInvariant()
  if ($n -match '^[a-z]:$') { return 'the whole disk' }
  $win = "$env:SystemRoot".TrimEnd('\').ToLowerInvariant()
  if ($win -and "$n\".StartsWith("$win\")) { return 'part of Windows' }
  $mine = @($env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA, $env:ProgramData, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:OneDrive, $env:TEMP)
  $mine += @('MyDocuments', 'Desktop', 'MyPictures', 'MyMusic', 'MyVideos', 'Programs', 'StartMenu' | ForEach-Object { [Environment]::GetFolderPath($_) })
  if ($env:USERPROFILE) { $mine += @('Documents', 'Desktop', 'Downloads', 'Pictures', 'Music', 'Videos', 'AppData', '.config', '.local', '.local\bin', '.local\share', '.ssh' | ForEach-Object { Join-Path $env:USERPROFILE $_ }) }
  if ($env:LOCALAPPDATA) { $mine += Join-Path $env:LOCALAPPDATA 'Programs' }
  foreach ($m in $mine) { if ($m -and "$($m.TrimEnd('\').ToLowerInvariant())\".StartsWith("$n\")) { return 'it is, or holds, one of your own folders' } }
  return ''
}
function Run-Exe($exe, [string[]]$argList, $timeoutSec = 900) {
  if ($Fake) {   # MS_TEST_FAKE_EXIT='<text>=<code>': a command line holding <text> returns <code> (tests of the fallbacks)
    $cl = "$exe $($argList -join ' ')"; Log "would run: $cl"
    if ($env:MS_TEST_FAKE_EXIT -match '^(.+)=(-?\d+)$' -and $cl.Contains($Matches[1])) { return [int]$Matches[2] }
    return 0
  }
  try {
    $p = Start-Process -FilePath $exe -ArgumentList $argList -PassThru -WindowStyle Hidden `
         -RedirectStandardOutput "$LogFile.out" -RedirectStandardError "$LogFile.err"
    $null = $p.Handle
    if (-not $p.WaitForExit($timeoutSec * 1000)) { try { $p.Kill() } catch {}; return 124 }
    foreach ($f in "$LogFile.out", "$LogFile.err") { if (Test-Path -LiteralPath $f) { Log (Get-Content -Raw -LiteralPath $f); Remove-Item -LiteralPath $f -Force } }
    return $p.ExitCode
  } catch { Log "could not start $exe : $_"; return 1 }
}
function Winget-ArpKeys($id) {
  # the entries winget wrote into Windows' list of programs for a portable package: key name <id>_<source>
  $roots = if ($env:MS_TEST_ARP_ROOT) { @($env:MS_TEST_ARP_ROOT) } else { @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall') }
  foreach ($r in $roots) { Get-ChildItem -LiteralPath $r -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like "${id}_*" } | ForEach-Object PSChildName }
}

# ---- what the setup installed -------------------------------------------------------------------------------
$items = @()
if (Test-Path -LiteralPath $Record) {
  foreach ($line in @(Get-Content -LiteralPath $Record -Encoding UTF8)) {
    $f = $line -split "`t"
    if ($f.Count -ge 3 -and $f[2]) { $items += [pscustomobject]@{ part = $f[0]; kind = $f[1]; target = $f[2]; line = $line } }
  }
}
# The pack folder and its daily update task can only have come from this setup, record or not (older setups kept none).
if (-not @($items | Where-Object { $_.kind -eq 'pack' }).Count) { $items += [pscustomobject]@{ part = 'core'; kind = 'pack'; target = $PackDir; line = '' } }
if (-not @($items | Where-Object { $_.kind -eq 'task' }).Count) { $items += [pscustomobject]@{ part = 'core'; kind = 'task'; target = $UpdateTask; line = '' } }
$course = @($items | Where-Object { $_.part -eq 'course' } | Select-Object -First 1)
$present = @($Groups.Keys | Where-Object { $g = $_; @($items | Where-Object { $_.part -eq $g }).Count })

Say "MetaScience course setup: remove what the setup installed   (log: $LogFile)"
if ($DryRun) { Write-Host 'DRY RUN: nothing will be changed.' -ForegroundColor Yellow }
if (-not (Test-Path -LiteralPath $Record)) {
  Say 'This computer has no record of the programs the setup installed (setups before November 2026 kept none).'
  Say 'So only the course pack and the daily update check of older setups can be removed here. To remove a program yourself:'
  Say 'Start menu > Settings > Apps > Installed apps.'
}

# ---- choose -------------------------------------------------------------------------------------------------
$chosen = @()
if ($Parts) {
  foreach ($w in @($Parts.ToLowerInvariant() -split '[,;\s]+' | Where-Object { $_ })) {
    if ($w -eq 'all') { $chosen += $present }
    elseif ($w -eq 'ai') { $chosen += 'core' }
    elseif ($Groups.Contains($w)) { $chosen += $w }
    elseif ($w -eq 'python') { }   # the Python course packages live in the course folder (asked separately)
    else { Say "Unknown part: $w. Use any of: rstudio, r, quarto, node, vscode, web, codex, claude, articles, vibe, consult, ai, all."; exit 2 }
  }
  $chosen = @($present | Where-Object { $chosen -contains $_ })
} elseif ($Yes) { Say 'Say what to remove with -Components (for example -Components rstudio,quarto, or -Components all).'; exit 2 }
else {
  Say ''
  Say 'The setup installed these on this computer. Things that were here before the setup are not listed and are never touched.'
  for ($i = 0; $i -lt $present.Count; $i++) {
    $g = $present[$i]; $extra = ''
    if ($g -eq 'r') { $n = @($items | Where-Object { $_.kind -eq 'rpkg' }).Count; if ($n) { $extra = " ($n R packages)" } }
    Say ("  {0}. {1}{2}" -f ($i + 1), $Groups[$g], $extra)
  }
  $a = "$(Read-Host 'Type the numbers to remove (for example 1 3), A for all of them, or press Enter to cancel')".Trim()
  if ($a -match '^(a|all)$') { $chosen = $present }
  elseif ($a) {
    foreach ($n in @($a -split '[,;\s]+' | Where-Object { $_ })) {
      if ($n -match '^\d+$' -and [int]$n -ge 1 -and [int]$n -le $present.Count) { $chosen += $present[[int]$n - 1] }
      else { Say "  '$n' is not a number from the list; nothing was removed."; exit 2 }
    }
    $chosen = @($present | Where-Object { $chosen -contains $_ })
  }
}
$delCourse = $false
if ($course.Count -and (Test-Path -LiteralPath $course[0].target)) {
  if ($Yes) { $delCourse = [bool]$RemoveCourse }
  elseif (-not $DryRun) {
    Say ''
    Say "Your course folder $($course[0].target) holds your course work, notes and the Python course packages."
    $a = "$(Read-Host 'To delete it too, type DELETE (this cannot be undone). Press Enter to keep it')".Trim()
    $delCourse = ($a -ceq 'DELETE')
  }
}
if (-not $chosen.Count -and -not $delCourse) { Say 'Nothing was removed.'; exit 0 }
# Mistral Vibe runs on the Python that uv keeps, which goes with the AI part (uvdata): left behind it would not start
if ($chosen -contains 'core' -and $present -contains 'vibe' -and $chosen -notcontains 'vibe') {
  $chosen = @($present | Where-Object { $_ -eq 'vibe' -or $chosen -contains $_ }); Say ''; Say 'Mistral Vibe is removed too: it runs on the Python that goes with the AI assistant.'
}
# The course pack holds this uninstall. If other parts the setup installed stay on this computer, the pack and its
# daily update stay too, so the student can come back and remove those parts later.
$keepPack = ($chosen -contains 'core') -and [bool]@($present | Where-Object { $_ -ne 'core' -and $chosen -notcontains $_ }).Count
if ($keepPack) { Say ''; Say 'The course pack stays until the other parts are removed, so you can run the uninstall again.' }
if (-not $Yes -and -not $DryRun) {
  $what = @($chosen | ForEach-Object { $Groups[$_] }); if ($delCourse) { $what += 'your course folder' }
  Say ''
  $a = "$(Read-Host "Remove: $($what -join '; ')? Windows may ask for permission for some programs. [y/N]")".Trim()
  if ($a -notmatch '^(y|yes)$') { Say 'Nothing was removed.'; exit 0 }
}

# ---- remove ---------------------------------------------------------------------------------------------------
# order: R packages before R, uv's own data before uv, the desktop app, the update task, programs, folders, the
# pack itself, and last the PATH entries whose folders are now gone
# (VS Code's add-ons before VS Code: its own command removes them)
$order = @{ rpkg = 0; uvdata = 1; app = 2; vsext = 2; task = 3; winget = 4; inno = 4; dir = 5; file = 5; pack = 6; path = 7; pathdir = 7; env = 7 }
# The daily update task of setups before 2026-11-24 goes in every uninstall, even one of a single part (owner
# directive 2026-11-24: nothing of the setup runs on its own); the pack stays while other parts stay.
$todo = @($items | Where-Object { $_.kind -eq 'task' -or ($chosen -contains $_.part -and -not ($keepPack -and $_.kind -eq 'pack')) } | Sort-Object { $order[$_.kind] })
if ($delCourse) { $todo += $course[0] }
$todo = @(foreach ($it in $todo) {
  $why = Refusal $it.kind $it.target
  if ($why) { Fail "$($it.kind) $($it.target)" "not removed, $why; the setup's record of what it installed may be damaged. Show this to the teacher" | Out-Null } else { $it }
})
$done = @()
Say ''
# Mistral Vibe can keep its sign-in in Windows' own password store, outside its folders: its own command signs out, first
# (it needs its Python). Only when the setup found no sign-in folder before it: otherwise the sign-in is the student's own.
$vb = @($todo | Where-Object { $_.part -eq 'vibe' -and $_.kind -eq 'file' -and $_.target -like '*\vibe.exe' -and (Test-Path -LiteralPath $_.target) } | Select-Object -First 1)
$vbHome = @($todo | Where-Object { $_.part -eq 'vibe' -and $_.kind -eq 'dir' -and $_.target -like '*\.vibe' -and (Test-Path -LiteralPath $_.target) })
if ($vb.Count -and $vbHome.Count) {
  if ($DryRun) { Say '  [dry-run] sign out of Mistral Vibe' }
  elseif ((Run-Exe $vb[0].target @('logout') 120) -eq 0 -or (Run-Exe $vb[0].target @('logout') 120) -eq 0) {   # twice: a slow laptop can pass Vibe's own 30-second limit
    Ok 'Mistral Vibe' 'signed out' }
  else { Say "  Mistral Vibe could not sign out by itself. Its sign-in may stay in Windows' Credential Manager (entries named ai.mistral.vibe); you can delete them there." }
}
$pk = @($todo | Where-Object { $_.kind -eq 'rpkg' })
if ($pk.Count) {
  $names = ($pk | ForEach-Object { "'$($_.target)'" }) -join ','
  $rs = Get-Command Rscript -ErrorAction SilentlyContinue
  if ($DryRun) { Say "  [dry-run] remove $($pk.Count) R packages" }
  elseif (-not $rs) { Fail 'R packages' 'R is not found, so its packages cannot be removed this way' }
  elseif ((Run-Exe $rs.Source @('-e', "`"suppressWarnings(remove.packages(c($names), lib=strsplit(Sys.getenv('R_LIBS_USER'), ';', fixed=TRUE)[[1]][1]))`"")) -eq 0) { Ok 'R packages' "$($pk.Count) removed"; $done += $pk }
  else { Fail 'R packages' "R could not remove them; see $LogFile" }
}
# VS Code add-ons the setup added: removed with VS Code's own command (an add-on the student had before is not in the
# record). Removing the Python add-on also removes the ones it brought, so whether each is gone is read from VS Code's
# own list afterwards. With VS Code already gone, its add-on folders are deleted directly.
$ext = @($todo | Where-Object { $_.kind -eq 'vsext' })
if ($ext.Count) {
  # tests: MS_TEST_CODE_DIR = a scratch add-on and settings folder, so the real VS Code command runs without touching a
  # real VS Code; with only MS_TEST_FAKE_UNINSTALL the command is just named in the log
  $iso = if ($env:MS_TEST_CODE_DIR) { @('--extensions-dir', (Join-Path $env:MS_TEST_CODE_DIR 'ext'), '--user-data-dir', (Join-Path $env:MS_TEST_CODE_DIR 'data')) } else { @() }
  $extDir = if ($env:MS_TEST_CODE_DIR) { Join-Path $env:MS_TEST_CODE_DIR 'ext' } else { Join-Path $env:USERPROFILE '.vscode\extensions' }
  $nameOnly = $Fake -and -not $env:MS_TEST_CODE_DIR
  $cli = @(Get-Command code -ErrorAction SilentlyContinue | ForEach-Object Source) +
         @((Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\bin\code.cmd'), (Join-Path $env:ProgramFiles 'Microsoft VS Code\bin\code.cmd'))
  # VS Code's own code command only: a "code" on PATH can be another editor built from VS Code (Cursor and others), and
  # running that one would remove the add-ons of the same name from that editor
  $codeCli = $cli | Where-Object { $_ -and (Test-Path -LiteralPath $_) -and ("$(@((& $_ --help) 2>$null | Select-Object -First 1))" -match '^Visual Studio Code( - Insiders)? [0-9]+[.][0-9]+') } | Select-Object -First 1
  if ($env:MS_TEST_NO_CODE) { $codeCli = $null }   # tests: VS Code already gone
  elseif ($nameOnly) { $codeCli = 'code' }
  if ($DryRun) { Say "  [dry-run] remove the VS Code add-ons $(($ext | ForEach-Object target) -join ', ')" }
  elseif ($codeCli) {
    $rc = @{}
    foreach ($it in $ext) {
      if ($nameOnly) { $rc[$it.target] = Run-Exe 'code' @('--uninstall-extension', $it.target); continue }
      Log "> $codeCli --uninstall-extension $($it.target)"
      (& $codeCli @iso --uninstall-extension $it.target) 2>&1 | ForEach-Object { Log "$_" }   # "not installed" when the Python add-on took it along
    }
    $left = if ($nameOnly) { @() } else { @((& $codeCli @iso --list-extensions) 2>$null | ForEach-Object { "$_".Trim().ToLowerInvariant() }) }
    $gone = @()
    foreach ($it in $ext) {
      if (($nameOnly -and $rc[$it.target] -eq 0) -or (-not $nameOnly -and $left -notcontains $it.target.ToLowerInvariant())) { $done += $it; $gone += $it.target }
      else { Fail "VS Code add-on $($it.target)" 'VS Code could not remove it; remove it in VS Code (Extensions view)' }
    }
    if ($gone.Count) { Ok 'VS Code add-ons' "removed: $($gone -join ', ')" }
  } else {   # VS Code is gone already: its add-on folders (named <id>-<version>) may still be there
    $okAll = $true
    foreach ($it in $ext) {
      foreach ($d in @(Get-ChildItem -LiteralPath $extDir -Directory -Filter "$($it.target)-*" -ErrorAction SilentlyContinue)) { if (-not (Remove-Folder $d.FullName)) { $okAll = $false } }
    }
    if ($okAll) { $done += $ext; Ok 'VS Code add-ons' 'VS Code is gone; its add-on folders were removed' } else { Fail 'VS Code add-ons' "could not delete some add-on folders in $extDir" }
  }
}
foreach ($it in $todo) {
  if ($it.kind -in 'rpkg', 'path', 'pathdir', 'vsext', 'renviron') { continue }   # renviron: Remove-RlibLine below
  $t = $it.target
  if ($DryRun) { Say "  [dry-run] $(if ($it.kind -eq 'env') { 'set back' } else { 'remove' }) $($it.kind) $t"; continue }
  switch ($it.kind) {
    'uvdata' {
      # uv's own clean-up makes its folders when there were none (real Mac 2026-12-04; d-f6cc3d): a uv folder missing
      # before these commands goes again, one already there stays
      $uvNew = @(@($env:UV_CACHE_DIR, (Join-Path $env:APPDATA 'uv'), (Join-Path $env:LOCALAPPDATA 'uv')) | Where-Object { $_ -and -not (Test-Path -LiteralPath $_) })
      $uv = Get-Command uv -ErrorAction SilentlyContinue
      if ($uv) { $null = Run-Exe $uv.Source @('cache', 'clean') 600; $null = Run-Exe $uv.Source @('python', 'uninstall', '--all') 600 }
      if ($Fake -and $env:MS_TEST_UV_MAKES_DIRS) { New-Item -ItemType Directory -Force -Path (Join-Path $env:APPDATA 'uv\python') | Out-Null }   # tests: what real uv does
      foreach ($d in $uvNew) {
        if (Test-Path -LiteralPath $d) { try { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction Stop; Log "removed $d (uv made it during the uninstall)" } catch { Log "could not remove $d`: $_" } }
      }
      Ok 'Python and downloads kept by uv' 'removed'; $done += $it
    }
    'app' {
      $entries = @(Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction SilentlyContinue |
                   ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object { $_.DisplayName -like $t })
      if (-not $entries.Count) { Ok $t 'already gone'; $done += $it; break }
      $okAll = $true
      foreach ($e in $entries) {
        $cmd = if ($e.QuietUninstallString) { $e.QuietUninstallString } else { "$($e.UninstallString) /S" }
        if ($cmd -match '^\s*"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $rest = $Matches[2] } else { $exe = ($cmd -split ' ', 2)[0]; $rest = ($cmd -split ' ', 2)[1] }
        if ((Run-Exe $exe @($rest) 600) -ne 0) { $okAll = $false }
      }
      if ($okAll) { Ok "$($entries[0].DisplayName)" 'removed'; $done += $it } else { Fail $t "its uninstaller reported a problem; see $LogFile" }
    }
    'task' {
      if ((Run-Exe 'schtasks.exe' @('/query', '/tn', "`"$t`"") 60) -ne 0) { $done += $it; break }
      if ((Run-Exe 'schtasks.exe' @('/delete', '/tn', "`"$t`"", '/f') 120) -eq 0) { Ok 'Daily update check' 'removed'; $done += $it } else { Fail 'Daily update check' "could not remove the task '$t'" }
    }
    'winget' {
      if (-not $Fake -and -not (Get-Command winget -ErrorAction SilentlyContinue)) { Fail $t 'winget (the Windows package installer) is missing; remove it in Settings > Apps'; break }
      $wq = @('--silent', '--accept-source-agreements', '--disable-interactivity')
      $code = Run-Exe 'winget' (@('uninstall', '--id', $t, '--exact') + $wq)
      # -1978335212 = "no installed package found". VM 2026-11-15: Node.js (a portable winget package) got it in a full
      # uninstall although it was installed; the same command alone removed it. Try once more, then by the entry
      # winget itself wrote into Windows' list of programs (its key name starts with the package id).
      if ($code -eq -1978335212) { Start-Sleep -Seconds $(if ($Fake) { 0 } else { 30 }); $code = Run-Exe 'winget' (@('uninstall', '--id', $t, '--exact') + $wq) }
      if ($code -eq -1978335212) {
        foreach ($k in @(Winget-ArpKeys $t)) { $code = Run-Exe 'winget' (@('uninstall', '--product-code', $k) + $wq); if ($code -ne 0) { break } }
      }
      if ($code -eq 0) { Ok $t 'removed'; $done += $it } else { Fail $t "winget could not remove it (exit $code); remove it in Settings > Apps" }
    }
    'inno' {   # a program the setup installed with its maker's installer (R next to an older R): its own uninstaller
      if (-not (Test-Path -LiteralPath $t)) { $done += $it; break }
      $un = Get-ChildItem -LiteralPath $t -Filter 'unins*.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($un) { $null = Run-Exe $un.FullName @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') 900; Start-Sleep -Seconds $(if ($Fake) { 0 } else { 3 }) }
      try { if (Test-Path -LiteralPath $t) { Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction Stop }; Ok $t 'removed'; $done += $it }
      catch { Fail $t "could not remove it (is the program still open?): $($_.Exception.Message)" }
    }
    'env' {   # TEMP or TMP, which the setup set to Windows' short name for the same folder (Use-PlainTemp): set back
      $name, $old = $t -split '=', 2
      $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
      try {
        $cur = [string]$key.GetValue($name, '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $curDir = [Environment]::ExpandEnvironmentVariables($cur); $oldDir = [Environment]::ExpandEnvironmentVariables($old)
        $fso = New-Object -ComObject Scripting.FileSystemObject
        $same = $false; try { $same = $fso.GetFolder($curDir).ShortPath -eq $fso.GetFolder($oldDir).ShortPath } catch {}
        if ($cur -ne $old -and $same) {   # still the setup's spelling of the same folder; a folder the student chose since stays
          if ($Fake) { Log "would set $name back to: $old" } else {
            $key.SetValue($name, $old, [Microsoft.Win32.RegistryValueKind]::ExpandString)
            try {   # tell Windows, so programs started from the Start menu see it without logging out
              if (-not ('MsUninstall.Env' -as [type])) {
                Add-Type -Namespace MsUninstall -Name Env -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Auto)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, UIntPtr w, string l, uint f, uint t, out UIntPtr r);'
              }
              $r = [UIntPtr]::Zero; [void][MsUninstall.Env]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$r)
            } catch { Log "$name broadcast failed: $_" }
          }
          Ok "Temporary folder ($name)" 'set back to its earlier name'
        } elseif ($cur -ne $old) { Log "$name is $cur now, not the setup's setting; left as it is" }
        $done += $it
      } catch { Fail "Temporary folder ($name)" "could not set it back to $old`: $($_.Exception.Message)" }
      finally { if ($key) { $key.Close() } }
    }
    { $_ -in 'dir', 'file', 'pack' } {
      if (-not (Test-Path -LiteralPath $t) -and -not (Is-Link $t)) { $done += $it; break }
      if (Remove-Folder $t) { Ok $t $(if ($script:Later -contains $t) { 'removed as soon as this command has finished' } else { 'removed' }); $done += $it }
      else { Fail $t "could not remove it (is a program from it still open?); see $LogFile" }
    }
  }
}
# a folder the setup put on PATH that is empty now (uv's .local\bin once uv.exe, uvx.exe and uvw.exe are gone; VM
# test 2026-11-15: it stayed, and so did its PATH entry): remove it, but only a folder this setup made itself (a
# 'pathdir' record, since 2026-11-16); an empty folder the student already had stays (d-c97c73).
foreach ($pth in @($todo | Where-Object { $_.kind -eq 'pathdir' })) {
  # [IO.Directory]::Delete refuses a folder that is not empty (or cannot be read) and never asks anything
  if (-not $DryRun -and (Test-Path -LiteralPath $pth.target -PathType Container)) {
    try { [IO.Directory]::Delete($pth.target); Log "removed the empty folder $($pth.target)" } catch {}
  }
  if (-not $DryRun -and -not (Test-Path -LiteralPath $pth.target)) { $done += $pth }   # gone: its record goes too
}
# PATH entries the setup added, whose folders are gone now
$gonePaths = @($todo | Where-Object { $_.kind -eq 'path' -and -not (Test-Path -LiteralPath $_.target) })
$allPaths = @($items | Where-Object { $_.kind -eq 'path' -and -not (Test-Path -LiteralPath $_.target) })
foreach ($pth in $allPaths) { if ($gonePaths.target -notcontains $pth.target) { $gonePaths += $pth } }
if ($gonePaths.Count -and -not $DryRun) { try {
  $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
  $raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
  $kind = $key.GetValueKind('Path')
  $drop = @($gonePaths | ForEach-Object { $_.target.TrimEnd('\').ToLowerInvariant() })
  $keep = @($raw -split ';' | Where-Object { $_ -and ($drop -notcontains [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLowerInvariant()) })
  if ($keep.Count -lt @($raw -split ';' | Where-Object { $_ }).Count) {
    if ($Fake) { Log "would set user PATH to: $($keep -join ';')" } else { $key.SetValue('Path', ($keep -join ';'), $kind) }
    Ok 'PATH' "$($drop.Count) folder(s) the setup had added were taken off"
  }
  $key.Close(); $done += $gonePaths
} catch { Fail 'PATH' "could not update your PATH: $($_.Exception.Message)" } }

function Remove-RenvironLine($f) {
  # lib/fix_pandoc.R adds two lines to R's ~/.Renviron (its marker, then PATH="<Quarto's pandoc folder>;${PATH}") so R
  # uses Quarto's pandoc; once that folder is gone the lines point nowhere and go (d-3c7627). R's "~" on Windows is the
  # Documents folder unless R_USER or HOME says otherwise, so the caller passes each of those.
  $mk = "# MetaScience setup: R uses Quarto's pandoc (the first pandoc on PATH is broken for this account)"
  if (-not $f -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { return }
  $lines = @([IO.File]::ReadAllLines($f))
  $i = [array]::IndexOf($lines, $mk)
  if ($i -lt 0) { return }
  $next = if ($i + 1 -lt $lines.Count) { $lines[$i + 1] } else { '' }
  $dir = if ($next -match '^PATH="([^;]*);') { $Matches[1] } else { '' }
  if ($dir -and (Test-Path -LiteralPath $dir)) { return }
  if ($DryRun) { Say "  [dry-run] take the setup's pandoc line out of $f"; return }
  Copy-Item -LiteralPath $f -Destination "$f.metascience-backup" -Force
  $keep = for ($k = 0; $k -lt $lines.Count; $k++) { if ($k -eq $i -or ($k -eq $i + 1 -and $next -match '^PATH="')) { continue }; $lines[$k] }
  [IO.File]::WriteAllLines($f, [string[]]@($keep))
  Ok 'R settings' "the setup's pandoc line was taken out of $f (a copy is in $f.metascience-backup)"
}
function Remove-RlibLine($f) {
  # lib/fix_rlib.R adds two lines to ~/.Renviron (its marker, then R_LIBS_USER="<plain folder>/R/win-library/%v;<old>")
  # so R keeps its packages in a plain-letter folder (d-b27948). Once no package is left in that folder (the course
  # packages were removed above), the folder and the lines go; a package the student added there keeps both.
  $mk = "# MetaScience setup: R packages in a plain-letter folder (pandoc cannot read folder names with non-English letters)"
  if (-not $f -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { return }
  $lines = @([IO.File]::ReadAllLines($f))
  $i = [array]::IndexOf($lines, $mk)
  if ($i -lt 0) { return }
  $next = if ($i + 1 -lt $lines.Count) { $lines[$i + 1] } else { '' }
  $rdir = if ($next -match '^R_LIBS_USER="([^;"]*)/win-library/%v[;"]') { $Matches[1] -replace '/', '\' } else { '' }
  if ($rdir -and (Test-Path -LiteralPath $rdir) -and @(Get-ChildItem -LiteralPath $rdir -Recurse -Filter DESCRIPTION -ErrorAction SilentlyContinue).Count) {
    Log "R packages are still in $rdir; its .Renviron line stays"; return
  }
  if ($rdir) { $why = Refusal 'dir' $rdir; if ($why) { Log "R package folder $rdir not removed: $why"; $rdir = '' } }   # the line can be edited: only a folder of its own is deleted
  if ($DryRun) { Say "  [dry-run] take the setup's R package folder line out of $f"; return }
  if ($rdir -and (Test-Path -LiteralPath $rdir)) { Remove-Folder $rdir | Out-Null }
  if ($rdir) { try { [IO.Directory]::Delete((Split-Path -Parent $rdir)) } catch {} }   # the account's own folder, once empty
  Copy-Item -LiteralPath $f -Destination "$f.metascience-backup" -Force
  $keep = for ($k = 0; $k -lt $lines.Count; $k++) { if ($k -eq $i -or ($k -eq $i + 1 -and $next -match '^R_LIBS_USER=')) { continue }; $lines[$k] }
  [IO.File]::WriteAllLines($f, [string[]]@($keep))
  Ok 'R settings' "the setup's R package folder line was taken out of $f (a copy is in $f.metascience-backup)"
}
$renvirons = @($env:R_USER, $env:HOME, [Environment]::GetFolderPath('MyDocuments'), $env:USERPROFILE) |
  Where-Object { $_ } | ForEach-Object { Join-Path $_ '.Renviron' } | Select-Object -Unique
foreach ($f in $renvirons) { try { Remove-RenvironLine $f } catch { Log "could not clean $f : $_" } }
foreach ($f in $renvirons) { try { Remove-RlibLine $f } catch { Log "could not clean $f : $_" } }
# the 'renviron' record goes once no .Renviron holds the setup's line any more (a line kept because the student's own
# packages are still in that folder keeps its record: the line is still the setup's)
$rl = @($todo | Where-Object { $_.kind -eq 'renviron' })
if ($rl.Count -and -not $DryRun) {
  $mkRlib = "# MetaScience setup: R packages in a plain-letter folder (pandoc cannot read folder names with non-English letters)"
  $still = @($renvirons | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) -and (@([IO.File]::ReadAllLines($_)) -contains $mkRlib) })
  if (-not $still.Count) { $done += $rl }
}

# ---- the pack's OpenCode add-on in a kept course folder (d-eaab8c) ----------------------------------------------
# With the setup's OpenCode removed, the add-on file the pack put in the course folder goes too, so another OpenCode
# that opens the folder later does not run it. Only when the student never changed it (same content as the pack's
# record of it); the course folder's other files are plain text and stay.
$ocGone = @($done | Where-Object { $_.part -eq 'core' -and $_.kind -eq 'dir' -and "$($_.target)".TrimEnd('\') -like '*\.opencode' }).Count
if ($ocGone -and -not ($delCourse -and $course.Count)) {
  $cdir = if ($course.Count) { $course[0].target } elseif ($env:METASCIENCE_DIR) { $env:METASCIENCE_DIR } else { Join-Path $env:USERPROFILE 'MetaScience' }
  $rel = '.opencode\plugins\free-ai-switch.js'
  $pf = Join-Path $cdir $rel
  if (Test-Path -LiteralPath $pf) {
    $want = ''; try { $want = "$((Get-Content -Raw -LiteralPath (Join-Path $cdir '.metascience\kit-hashes.json') | ConvertFrom-Json).$rel)" } catch {}
    if ($want -and (Get-FileHash -LiteralPath $pf).Hash -eq $want) {
      if ($DryRun) { Say "  [dry-run] remove $pf" }
      else {
        Remove-Item -LiteralPath $pf -Force; Remove-Item -LiteralPath "$pf.bak" -Force -ErrorAction SilentlyContinue
        foreach ($d in (Join-Path $cdir '.opencode\plugins'), (Join-Path $cdir '.opencode')) { try { [IO.Directory]::Delete($d) } catch {} }   # only when empty
        Ok 'OpenCode add-on in your course folder' 'removed'
      }
    } else { Log "kept $pf (changed since the setup put it there, or no record of it)" }
  }
}

# ---- keep the record true ------------------------------------------------------------------------------------
if (-not $DryRun) {
  $left = @($items | Where-Object { $_.line -and ($done.line -notcontains $_.line) } | ForEach-Object { $_.line })
  # with the AI part gone (the pack, and this script with it) only a kept course folder may remain: forget the record
  if ($chosen -contains 'core' -and -not @($left | Where-Object { $_ -notmatch "^course`t" }).Count) {
    if (-not (Remove-Folder $StateDir)) { Log "could not remove $StateDir" }     # nothing of the setup is left
  } elseif (Test-Path -LiteralPath $StateDir) {
    if ($left.Count) { Set-Content -LiteralPath $Record -Value $left -Encoding UTF8 } else { Remove-Item -LiteralPath $Record -Force -ErrorAction SilentlyContinue }
    # a removed part must not come back with the next update or the next run of the setup
    $pf = Join-Path $StateDir 'parts.txt'
    if (Test-Path -LiteralPath $pf) {
      $keepParts = @(((Get-Content -LiteralPath $pf -Raw) -replace '\ball\b', 'r rstudio quarto python node vscode web codex claude') -split '\s+' | Select-Object -Unique | Where-Object { $_ -and $_ -ne 'none' -and ($chosen -notcontains $_) -and -not ($_ -eq 'rstudio' -and $chosen -contains 'r') })
      Set-Content -LiteralPath $pf -Value $(if ($keepParts.Count) { $keepParts -join ' ' } else { 'none' }) -Encoding ASCII
    }
  }
}
Say ''
if ($script:Failed) { Say "Some things could not be removed (see the FAIL lines). Log: $LogFile"; exit 1 }
if ($script:Later.Count -and $WaitPid -le 0) { Say 'Close this window to finish: the rest of the setup folder is removed then.' }
Say 'Done.'; exit 0
