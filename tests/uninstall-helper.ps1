# The uninstall's later-removal helper (lib\uninstall-windows.ps1 Remove-Later, d-35f4c8): a detached PowerShell that
# waits for the install-windows.cmd that started the uninstall to end, then deletes the pack folder once nothing holds
# it. Measured here, on this computer, with the real function: (1) no window becomes visible while it runs, counted
# system-wide (any process: a default terminal such as Windows Terminal can take over a new console and show it even
# when Hidden was asked for), with a control that opens a console window and must be seen; (2) it waits for the process
# it was told to wait for; (3) it deletes the folder once the folder is free; (4) it ends by itself.
# Takes about 30 seconds. Run: powershell -ExecutionPolicy Bypass -File tests\uninstall-helper.ps1 [-Script <uninstall-windows.ps1>]
param([string]$Script = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Script) { $Script = Join-Path $root 'lib\uninstall-windows.ps1' }
$work = Join-Path $env:TEMP ("ms-unhelper-{0}" -f [guid]::NewGuid())
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }

Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class VisWin {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  public static List<string> List() {
    var r = new List<string>();
    EnumWindows((h, l) => { if (IsWindowVisible(h)) { uint p; GetWindowThreadProcessId(h, out p);
      var c = new StringBuilder(256); GetClassName(h, c, 256); var t = new StringBuilder(256); GetWindowText(h, t, 256);
      r.Add(h.ToInt64() + "|" + p + "|" + c + "|" + t); } return true; }, IntPtr.Zero);
    return r;
  }
}
'@
function New-Windows($before) {   # visible top-level windows now that were not there before, as "pid name class title"
  @([VisWin]::List() | Where-Object { $before -notcontains $_ } | ForEach-Object {
    $f = $_ -split '\|', 4; $n = (Get-Process -Id ([int]$f[1]) -ErrorAction SilentlyContinue).ProcessName
    "$($f[1]) $n $($f[2]) '$($f[3])'" })
}

$tokens = $null; $errs = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($Script, [ref]$tokens, [ref]$errs)
$def = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in 'Remove-Later' }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
$holder = $null; $waitFor = $null
try {
  New-Item -ItemType Directory -Force -Path (Join-Path $work 'pack\sub') | Out-Null
  Set-Content -LiteralPath (Join-Path $work 'pack\sub\f.txt') -Value 'x'

  # control: a console window opened the ordinary way must be seen by the same count (a zero must be a real zero)
  $before = [VisWin]::List()
  $ctl = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', 'ping -n 10 127.0.0.1 >nul' -PassThru
  $seen = @(); for ($i = 0; $i -lt 40 -and -not $seen.Count; $i++) { Start-Sleep -Milliseconds 250; $seen = New-Windows $before }
  try { Stop-Process -Id $ctl.Id -Force -ErrorAction SilentlyContinue } catch {}
  Check 'control: a console window opened the ordinary way is seen' ($seen.Count -gt 0) 'none seen: this count cannot see windows here'
  Start-Sleep -Seconds 2

  # the folder is held (a process works in it) for 5 s, and the cmd to wait for runs 12 s: deleting it before 12 s
  # would mean the helper did not wait
  $holder = Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile', '-Command', 'Start-Sleep -Seconds 5' -WorkingDirectory (Join-Path $work 'pack\sub') -WindowStyle Hidden -PassThru
  $waitFor = Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile', '-Command', 'Start-Sleep -Seconds 12' -WindowStyle Hidden -PassThru
  Start-Sleep -Seconds 2
  $before = [VisWin]::List()
  $t0 = Get-Date
  $ok = & ([scriptblock]::Create("$def`n`$WaitPid = $($waitFor.Id); `$LogFile = '$work\u.log'; function Log(`$m) { Add-Content -LiteralPath `$LogFile -Value `$m }`nRemove-Later '$work\pack'"))
  Check 'the helper starts' ($ok -eq $true)
  Start-Sleep -Milliseconds 500
  $helper = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -match "Wait-Process -Id $($waitFor.Id)\b" })
  Check 'the helper is a separate process' ($helper.Count -eq 1) "found $($helper.Count)"
  $hid = if ($helper.Count) { [int]$helper[0].ProcessId } else { 0 }

  $shown = @(); $goneWhileWaiting = $false; $goneAt = $null; $endedAt = $null
  while (((Get-Date) - $t0).TotalSeconds -lt 60) {
    $shown += New-Windows $before
    if (-not $waitFor.HasExited -and -not (Test-Path -LiteralPath (Join-Path $work 'pack'))) { $goneWhileWaiting = $true }
    if (-not $goneAt -and -not (Test-Path -LiteralPath (Join-Path $work 'pack'))) { $goneAt = ((Get-Date) - $t0).TotalSeconds }
    if (-not $endedAt -and $hid -and -not (Get-Process -Id $hid -ErrorAction SilentlyContinue)) { $endedAt = ((Get-Date) - $t0).TotalSeconds }
    if ($goneAt -and $endedAt) { break }
    Start-Sleep -Milliseconds 200
  }
  $shown = @($shown | Sort-Object -Unique)
  # windows of other programs the person at this computer opened meanwhile are not the helper's: only console hosts,
  # terminals and PowerShell count
  $ours = @($shown | Where-Object { $_ -match ' (powershell|pwsh|conhost|OpenConsole|WindowsTerminal|cmd) ' })
  Check 'no console or terminal window became visible while the helper ran' ($ours.Count -eq 0) ($ours -join '; ')
  Check 'it waited for the process it was told to wait for' (-not $goneWhileWaiting)
  Check 'it deleted the folder once the folder was free' ($null -ne $goneAt -and $holder.HasExited) "gone at $goneAt s"
  Check 'it ended by itself' ($null -ne $endedAt) 'still running after 60 s'
  "measured: folder gone at $([Math]::Round([double]$goneAt,1)) s, helper ended at $([Math]::Round([double]$endedAt,1)) s (the folder was held 5 s; the waited-for process ran 12 s)"
  if ($shown.Count) { "other windows shown meanwhile (not counted): $($shown -join '; ')" }
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  foreach ($p in $holder, $waitFor) { if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"RESULT pass=$pass fail=$fail"
if ($fail) { exit 1 }
