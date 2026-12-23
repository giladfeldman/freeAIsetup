# setup-windows.ps1 Setup-Proxy (production 2026-11-30: HTTPS_PROXY pointed at a VPN app that was not running; the
# setup said "Windows is set to ..." and pointed at the Windows proxy page, while the cause was the account's variable,
# which PowerShell's own downloads ignore and OpenCode follows). Tested as a class: each source (HTTPS_PROXY,
# HTTP_PROXY, the Windows setting) x dead or answering. No network; the Windows setting is a stand-in.
#   powershell -ExecutionPolicy Bypass -File tests\proxy.ps1 [-Root <folder>]   (another folder = the old code)
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$pass = 0; $fail = 0
function Check($name, $ok, $detail = '') { if ($ok) { $script:pass++ } else { $script:fail++; "FAIL $name  $detail" } }
$t = $null; $e = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'setup-windows.ps1'), [ref]$t, [ref]$e)
$ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in 'Setup-Proxy', 'Proxy-Shown' }, $true) |
  ForEach-Object { Invoke-Expression ($_.Extent.Text -replace '^\s*function\s+', 'function global:') }
$global:Rows = New-Object Collections.ArrayList
function global:Log($m) { [void]$global:Rows.Add("LOG $m") }
function global:Say($m) { [void]$global:Rows.Add("SAY $m") }
function global:Ok($a, $b) { [void]$global:Rows.Add("OK $a $b") }
function global:Warn($a, $b) { [void]$global:Rows.Add("WARN $a $b") }
$global:Reg = $null
function global:Get-ItemProperty { return $global:Reg }   # the Windows proxy setting, as the test sets it

$saved = @{ hs = $env:HTTPS_PROXY; h = $env:HTTP_PROXY; n = $env:NO_PROXY }
$l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $l.Start(); $live = $l.LocalEndpoint.Port
$d = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $d.Start(); $dead = $d.LocalEndpoint.Port; $d.Stop()
function Run($hs, $h, $regval) {
  $global:Rows.Clear(); $env:HTTPS_PROXY = $hs; $env:HTTP_PROXY = $h; $global:Reg = $regval; $script:DeadProxy = $null
  Setup-Proxy
  return ($global:Rows -join "`n")
}
try {
  $o = Run "http://127.0.0.1:$dead" $null $null
  Check 'dead HTTPS_PROXY: the warning names the variable' ($o -match "WARN Proxy the setting HTTPS_PROXY of this account") $o
  Check 'dead HTTPS_PROXY: the fix is the environment variables page, not the Windows proxy page' ($o -match 'environment variables' -and $o -notmatch 'Network & internet') $o
  $o = Run $null "http://127.0.0.1:$dead" $null
  Check 'dead HTTP_PROXY: found and named' ($o -match "WARN Proxy the setting HTTP_PROXY of this account") $o
  $o = Run $null $null ([pscustomobject]@{ ProxyEnable = 1; ProxyServer = "127.0.0.1:$dead"; AutoConfigURL = $null })
  Check 'dead Windows setting: the Windows proxy page' ($o -match 'WARN Proxy Windows is set to' -and $o -match 'Network & internet') $o
  $o = Run "http://127.0.0.1:$live" $null $null
  Check 'answering HTTPS_PROXY: no warning, named as the variable' ($o -notmatch 'WARN' -and $o -match "OK Proxy .*HTTPS_PROXY") $o
  $o = Run $null $null ([pscustomobject]@{ ProxyEnable = 1; ProxyServer = "127.0.0.1:$live"; AutoConfigURL = $null })
  Check 'answering Windows setting: no warning' ($o -notmatch 'WARN' -and $o -match 'OK Proxy .*set in Windows') $o
  $o = Run $null $null $null
  Check 'no proxy at all: nothing said' ($o -eq '') $o
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  $l.Stop(); $env:HTTPS_PROXY = $saved.hs; $env:HTTP_PROXY = $saved.h; $env:NO_PROXY = $saved.n
}
"proxy: $pass passed, $fail failed"
if ($fail) { exit 1 }
