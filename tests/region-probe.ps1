# Region probe: can a student on THIS network reach everything the setup and the free AI need?
#
# Run it on the network you want to test (for example in Hong Kong with the university VPN switched OFF):
#   powershell -ExecutionPolicy Bypass -File tests\region-probe.ps1
# It writes tmp\region-probe-<country>-<date>.json and prints a short table. Nothing is installed: OpenCode v2 is
# downloaded into tmp\region-probe\ only if no OpenCode 2.x is on this computer, and it is run with --standalone so no
# background service is left behind. No account, key or personal data is sent; the AI test is one "PONG" message per
# free model, sent from an empty scratch folder in which every tool is denied.
param([string]$OpenCodeVersion = '2.4.2', [int]$ModelTimeout = 120)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path $root 'tmp\region-probe'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$result = [ordered]@{ when = (Get-Date).ToString('s'); country = ''; city = ''; network = ''; vpn_adapters = @(); hosts = @(); opencode = ''; models = @() }

# 1. where this computer appears to be on the internet (the services decide by this address)
try {
  $ip = Invoke-RestMethod -Uri 'https://ipinfo.io/json' -TimeoutSec 15
  $result.country = "$($ip.country)"; $result.city = "$($ip.city)"; $result.network = "$($ip.org)"
} catch { $result.country = 'unknown' }
$result.vpn_adapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match 'AnyConnect|VPN|WireGuard|TAP|Tunnel|Fortinet|GlobalProtect|Zscaler' } | ForEach-Object { $_.InterfaceDescription })
Write-Host "Seen on the internet as: $($result.country) $($result.city) ($($result.network))"
if ($result.vpn_adapters.Count) { Write-Host "WARNING: a VPN looks switched on ($($result.vpn_adapters -join ', ')). Switch it off to test this network itself." -ForegroundColor Yellow }

# 2. every site the setup downloads from, the free AI, and the optional free AI accounts.
#    'any HTTP answer' = reachable; only a network failure or a region refusal counts as blocked.
$hosts = [ordered]@{
  'https://github.com'                                  = 'setup downloads (OpenCode, Git, uv)'
  'https://objects.githubusercontent.com'               = 'GitHub download files'
  'https://raw.githubusercontent.com'                   = 'pack updates'
  'https://cdn.jsdelivr.net'                            = 'pack updates (second source)'
  'https://opencode.ai'                                 = 'OpenCode free models'
  'https://registry.npmjs.org'                          = 'OpenCode (second source), Node tools'
  'https://registry.npmmirror.com'                      = 'mirror used when GitHub is blocked'
  'https://pypi.org'                                    = 'Python packages'
  'https://cloud.r-project.org'                         = 'R'
  'https://cdn.winget.microsoft.com'                    = 'Windows installer source'
  'https://marketplace.visualstudio.com'                = 'VS Code add-ons'
  'https://openrouter.ai/api/v1/models'                 = 'OpenRouter (backup free AI account)'
  'https://api.groq.com/openai/v1/models'               = 'Groq (optional free AI account)'
  'https://generativelanguage.googleapis.com/v1beta/models' = 'Google Gemini (optional free AI account)'
  'https://integrate.api.nvidia.com/v1/models'          = 'NVIDIA (optional free AI account)'
  'https://router.requesty.ai/v1/models'                = 'Requesty (optional free AI account)'
  'https://api.z.ai/api/paas/v4/models'                 = 'Z.ai (optional free AI account)'
  'https://api.cloudflare.com/client/v4/accounts/0/ai/v1/models' = 'Cloudflare Workers AI (optional free AI account)'
  'https://api.blablador.fz-juelich.de/v1/models'       = 'Blablador (optional free AI account)'
}
foreach ($u in $hosts.Keys) {
  $code = 0; $note = ''
  try { $r = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 20 -MaximumRedirection 5; $code = [int]$r.StatusCode }
  catch {
    if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode
      try { $sr = New-Object IO.StreamReader($_.Exception.Response.GetResponseStream()); $note = $sr.ReadToEnd() } catch {} }
    else { $note = $_.Exception.Message }
  }
  $region = $note -match 'not (available|supported) in your (country|region|location)|unsupported_country|location is not supported|region'
  $ok = ($code -gt 0) -and -not $region
  $result.hosts += [ordered]@{ url = $u; purpose = $hosts[$u]; status = $code; reachable = $ok; region_refusal = [bool]$region; note = ($note -replace '\s+', ' ').Substring(0, [Math]::Min(200, ($note -replace '\s+', ' ').Length)) }
  Write-Host ('{0,-6} {1,-4} {2}  ({3})' -f $(if ($ok) { 'OK' } elseif ($region) { 'REGION' } else { 'FAIL' }), $code, $u, $hosts[$u])
}

# 3. OpenCode v2 and every free model it lists, one PONG each
$oc = $null
$cmd = Get-Command opencode -ErrorAction SilentlyContinue
if ($cmd) { $v = "$((& $cmd.Source --version) 2>$null)"; if ($v -match '(^|v)2\.') { $oc = $cmd.Source } }
if (-not $oc) {
  $exe = Join-Path $work "v$OpenCodeVersion\opencode.exe"
  if (-not (Test-Path $exe)) {
    $zip = Join-Path $work 'oc.zip'
    $src = @("https://github.com/anomalyco/opencode/releases/download/v$OpenCodeVersion/opencode-windows-x64-baseline.zip")
    foreach ($s in $src) { try { Invoke-WebRequest -Uri $s -OutFile $zip -UseBasicParsing -TimeoutSec 300; Expand-Archive -LiteralPath $zip -DestinationPath (Split-Path $exe) -Force; break } catch { Write-Host "download failed: $s" } }
    if (-not (Test-Path $exe)) {
      $tgz = Join-Path $work 'oc.tgz'
      foreach ($reg in 'https://registry.npmjs.org', 'https://registry.npmmirror.com') {
        try { Invoke-WebRequest -Uri "$reg/@opencode/cli-windows-x64-baseline/-/cli-windows-x64-baseline-$OpenCodeVersion.tgz" -OutFile $tgz -UseBasicParsing -TimeoutSec 300
              New-Item -ItemType Directory -Force -Path (Split-Path $exe) | Out-Null; & tar.exe -xzf $tgz -C (Split-Path $exe)
              $f = Get-ChildItem (Split-Path $exe) -Recurse -Filter 'opencode.exe' | Select-Object -First 1
              if ($f) { Copy-Item $f.FullName $exe -Force; Write-Host "OpenCode from $reg"; break } } catch { Write-Host "download failed: $reg" }
      }
    }
  }
  if (Test-Path $exe) { $oc = $exe }
}
function Invoke-Timed([string]$exe, [string[]]$argv, [string]$cwd, [int]$seconds) {
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $exe; $psi.Arguments = ($argv | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
  $psi.WorkingDirectory = $cwd; $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
  $p = [Diagnostics.Process]::Start($psi)
  $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit($seconds * 1000)) { & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null; return @{ code = 124; text = 'timed out ' + $out.Result + $err.Result } }
  return @{ code = $p.ExitCode; text = $out.Result + $err.Result }
}
if ($oc) {
  $result.opencode = "$((& $oc --version) 2>$null)"
  Write-Host "OpenCode: $($result.opencode)"
  $scratch = Join-Path $work 'scratch'; New-Item -ItemType Directory -Force -Path $scratch | Out-Null
  Set-Content -LiteralPath (Join-Path $scratch 'opencode.json') -Encoding ascii -Value '{ "$schema": "https://opencode.ai/config.json", "share": "disabled", "permission": { "edit": "deny", "bash": "deny", "webfetch": "deny" } }'
  $list = Invoke-Timed $oc @('models', '--standalone') $scratch 120
  $free = @($list.text -split "`r?`n" | Where-Object { $_ -match '^opencode/\S+-free$' })
  if (-not $free.Count) { Write-Host "No free models listed. OpenCode said: $($list.text.Substring(0, [Math]::Min(400, $list.text.Length)))" -ForegroundColor Yellow }
  foreach ($m in $free) {
    $r = Invoke-Timed $oc @('run', '--standalone', '-m', $m, 'Reply with exactly the word PONG') $scratch $ModelTimeout
    $ok = $r.text -match 'PONG'
    $why = if ($ok) { '' } else { (($r.text -split "`r?`n") | Where-Object { $_ -match 'error|message|limit|region|country|support|denied|unavailable' } | Select-Object -First 3) -join ' | ' }
    $result.models += [ordered]@{ model = $m; answered = $ok; exit = $r.code; error = $why }
    Write-Host ('{0,-6} {1}  {2}' -f $(if ($ok) { 'OK' } else { 'FAIL' }), $m, $why)
  }
} else { Write-Host 'OpenCode v2 could not be downloaded on this network: that alone is a finding.' -ForegroundColor Yellow }

$cc = if ($result.country) { $result.country } else { 'unknown' }
$file = Join-Path $root ("tmp\region-probe-{0}-{1}.json" -f $cc, (Get-Date -Format 'yyyyMMdd-HHmm'))
$result | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $file -Encoding utf8
Write-Host ''
Write-Host "Saved: $file"
Write-Host 'Switch the VPN back on, then tell Claude the probe is done.'
