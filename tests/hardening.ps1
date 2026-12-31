# What the setup does with an unexpected answer, a login inside a proxy address, a damaged record of installed programs
# or an unusable release list (Windows code; the Mac/Linux twin is tests/hardening.sh). Calls single functions with
# stand-ins: installs, deletes and sends nothing.
#   powershell -ExecutionPolicy Bypass -File tests\hardening.ps1 [-Root <folder>]   (another folder = the old code)
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$pass = 0; $fail = 0
function Check($name, $ok, $detail = '') { if ($ok) { $script:pass++; "PASS $name" } else { $script:fail++; "FAIL $name  $detail" } }
function Funcs($file) {
  $t = $null; $e = $null; $h = @{}
  $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root $file), [ref]$t, [ref]$e)
  if ($e.Count) { throw "$file does not parse: $($e[0].Message)" }
  $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $h[$_.Name] = $_.Extent.Text }
  return $h
}
$script:rows = @(); function Say($t) { $script:rows += "$t" }; function Log($t) { $script:rows += "LOG $t" }
function Ok($a, $b) { $script:rows += "OK $a $b" }; function Warn($a, $b) { $script:rows += "WARN $a $b" }
$saved = @{}; foreach ($n in 'HTTPS_PROXY', 'HTTP_PROXY', 'NO_PROXY') { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
try {
  $f = Funcs 'setup-windows.ps1'
  # 1. a report is sent only on Enter or a typed yes
  $DryRun = $false; $Yes = $false; $FromUpdate = $false; $script:Failed = 1
  function Send-Log { $script:did += 'report ' }; function Start-Doctor { $script:did += 'helper ' }; function Read-Host($p) { $script:ans }
  . ([scriptblock]::Create($f['Offer-Help']))
  foreach ($a in '', 'y', 'Yes', ' yes ') { $script:did = ''; $script:ans = $a; Offer-Help; Check "answer [$a]: report sent, helper started" ($script:did -eq 'report helper ') $script:did }
  foreach ($a in 'n', 'No', 'NO', 'nope', 'never', 'no thanks', ' n', 'q') { $script:did = ''; $script:ans = $a; Offer-Help; Check "answer [$a]: nothing sent or started" ($script:did -eq '') $script:did }
  $cond = [regex]::Match((Get-Content -Raw (Join-Path $Root 'install.ps1')), 'if \((\$a -(?:not)?match [^)]*\)?[^)]*)\) \{ return \}').Groups[1].Value
  foreach ($a in '', 'y', 'YES') { Check "install.ps1, answer [$a]: sent" (-not (Invoke-Expression $cond)) }
  foreach ($a in 'n', 'No', 'nope', 'q') { Check "install.ps1, answer [$a]: not sent" ([bool](Invoke-Expression $cond)) }

  # 2. Smart App Control: only the whole word "continue" (or C) goes on; "Cancel" stops
  . ([scriptblock]::Create((($f['Check-SmartAppControl'] -replace 'exit 2', 'return "STOPPED"') -replace "Start-Process 'windowsdefender[^\r\n]*", '')))
  function Get-SacState { if ($script:n++ -gt 3) { 'Off' } else { 'On' } }; function Send-Result($x) {}
  foreach ($c in @{ a = 'Q'; w = 'stop' }, @{ a = 'quit'; w = 'stop' }, @{ a = 'Cancel'; w = 'stop' }, @{ a = 'C'; w = 'go' }, @{ a = 'continue'; w = 'go' }, @{ a = 'close'; w = 'ask' }) {
    $script:n = 0; $script:rows = @(); $script:ans = $c.a; $r = Check-SmartAppControl
    $got = if ($r -contains 'STOPPED') { 'stop' } elseif ($script:rows -match 'still ON') { 'go' } else { 'ask' }
    Check "Smart App Control, answer [$($c.a)]: $($c.w)" ($got -eq $c.w) $got
  }

  # 3. a login inside a proxy address: on the way to the programs, never on the screen, in the log or in later messages
  foreach ($n in 'Proxy-Shown', 'Setup-Proxy') { if ($f[$n]) { . ([scriptblock]::Create($f[$n])) } }
  $reg = $null; function Get-ItemProperty { $script:reg }
  $l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $l.Start(); $live = $l.LocalEndpoint.Port
  $d = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $d.Start(); $dead = $d.LocalEndpoint.Port; $d.Stop()
  foreach ($p in $live, $dead) { foreach ($src in 'variable', 'variable, @ in the password', 'Windows setting', 'script address') {
    $env:HTTPS_PROXY = $null; $env:HTTP_PROXY = $null; $script:rows = @(); $script:DeadProxy = $null; $script:reg = $null
    if ($src -like 'variable*') { $env:HTTPS_PROXY = "http://jane:pa$(if ($src -match '@') { '@' })ss@127.0.0.1:$p" }
    elseif ($src -eq 'Windows setting') { $script:reg = [pscustomobject]@{ ProxyEnable = 1; ProxyServer = "jane:pass@127.0.0.1:$p"; AutoConfigURL = $null } }
    else { $env:HTTPS_PROXY = "http://127.0.0.1:$p"; $script:reg = [pscustomobject]@{ ProxyEnable = 0; ProxyServer = ''; AutoConfigURL = 'http://jane:pass@proxy.example/p.pac' } }
    Setup-Proxy; $all = "$($script:rows -join "`n") $script:DeadProxy"
    Check "proxy login never shown or logged ($src, $(if ($p -eq $live) { 'answers' } else { 'dead' }))" ($all -notmatch 'jane|ss@' -and $all -match "127\.0\.0\.1:$p") $all
    if ($p -eq $live -and $src -eq 'variable') { Check 'the programs still get the login' ($env:HTTP_PROXY -match 'jane:pass@') }
  } }
  $l.Stop()

  # 4. a release list: no path that leaves the folder (either slash), no odd version, no empty list
  foreach ($file in 'install.ps1', 'update\update.ps1') {
    $text = Get-Content -Raw (Join-Path $Root $file)
    $c = [scriptblock]::Create([regex]::Match($text, 'if \((\$rel -match .*?)\) \{ throw "unsafe path').Groups[1].Value)
    foreach ($rel in '../x', 'a/../../x', '..\..\x', 'a\..\..\x', '\x', '/x', 'C:/x') { Check "$file refuses [$rel]" ([bool](& $c)) }
    foreach ($rel in 'lib/ok.ps1', 'course-kit/.opencode/plugins/a..b.js') { Check "$file accepts [$rel]" (-not (& $c)) }
    $m = [regex]::Match($text, '\$\(\$manifest\.version\)" -notmatch (''[^'']+'')'); $pat = if ($m.Success) { Invoke-Expression $m.Groups[1].Value } else { '' }
    foreach ($v in '..', '..\..\x', '', '1', 'a.b') { Check "$file refuses version [$v]" ($pat -and $v -notmatch $pat) }
    Check "$file accepts version [2026.12.22.1]" ($pat -and '2026.12.22.1' -match $pat)
  }
  Check 'update.ps1 refuses a list without the setup before it changes the pack' ((Get-Content -Raw (Join-Path $Root 'update\update.ps1')) -match "ContainsKey\('setup-windows\.ps1'\)\) \{ throw")

  # 5. the uninstall's own check of a recorded line (only the check: nothing is removed here)
  $u = Funcs 'lib\uninstall-windows.ps1'; $UpdateTask = 'MetaScience pack update'
  Check 'the uninstaller checks each recorded line' ([bool]$u['Refusal'])
  if ($u['Refusal']) {
    . ([scriptblock]::Create($u['Refusal'])); $h = $env:USERPROFILE; $la = $env:LOCALAPPDATA
    foreach ($c in @('dir', $h), @('dir', "$h\Documents"), @('dir', "$h\Documents\"), @('dir', "$h\x\..\Documents"), @('dir', "$h/Documents"), @('dir', 'C:\'), @('dir', 'C:'), @('dir', 'C:\Users'), @('dir', $env:SystemRoot),
      @('dir', "$env:SystemRoot\System32"), @('dir', $env:ProgramFiles), @('dir', $la), @('dir', "$la\Programs"), @('dir', 'Documents'), @('dir', "$h\*"), @('dir', '\\server\share'), @('inno', "$h\Documents"), @('file', $h), @('pack', $h),
      @('rpkg', "x'); cat('y"), @('vsext', '*'), @('app', '*'), @('app', 'A*'), @('winget', '--all'), @('winget', 'a b'), @('env', 'Path=C:\x'), @('task', 'Another task'), @('mystery', 'x')) {
      Check "refused: $($c[0]) $($c[1])" ([bool](Refusal $c[0] $c[1])) }
    foreach ($c in @('dir', "$la\Programs\Quarto"), @('dir', "$h\.claude"), @('file', "$h\.local\bin\uv.exe"), @('file', "$h\.claude.json"), @('inno', "$la\Programs\R\R-4.6.2"), @('pack', "$la\MetaScience\pack"), @('dir', "$h\MetaScience"),
      @('dir', "$env:ProgramData\metascience-1a2b3c4d\Quarto"), @('rpkg', 'data.table'), @('vsext', 'sst-dev.opencode'), @('app', 'OpenCode*'), @('winget', 'OpenJS.NodeJS.LTS'), @('winget', 'Posit.RStudio'), @('env', "TEMP=$la\Temp"),
      @('task', $UpdateTask), @('uvdata', 'Python and downloads kept by uv'), @('renviron', 'R_LIBS_USER'), @('path', "$h\.local\bin"), @('pathdir', "$h\.local\bin")) {
      Check "accepted: $($c[0]) $($c[1])" (-not (Refusal $c[0] $c[1])) (Refusal $c[0] $c[1]) }
  }
  # course files: an old file that cannot be replaced is a failure and is not remembered as current; a changed file stays
  & {
    . ([scriptblock]::Create($f['Setup-CourseFolder']))
    function Step($a) {}; function Have($n) { $false }; function Record-Install {}; function Fail($a, $b) { $script:rows += "FAIL-ROW $a $b" }
    $ErrorActionPreference = 'Continue'   # as in the setup
    $DryRun = $false; $w = Join-Path ([IO.Path]::GetTempPath()) "ms-course-$([guid]::NewGuid().ToString('N'))"
    $KitDir = "$w\kit"; $CourseDir = "$w\course"; $lock = $null
    try {
      $null = New-Item -ItemType Directory -Force -Path "$KitDir\check", "$CourseDir\check"
      'new' | Set-Content "$KitDir\check\b.py"; 'new' | Set-Content "$KitDir\a.md"; 'mine' | Set-Content "$CourseDir\a.md"; 'old' | Set-Content "$CourseDir\check\b.py"
      $lock = [IO.File]::Open("$CourseDir\check\b.py", 'Open', 'Read', 'Read')
      $script:rows = @(); Setup-CourseFolder 2>$null
      Check 'course file that cannot be replaced: a failure that names it' ([bool]($script:rows -match 'FAIL-ROW Course folder 1 course.*b\.py')) ($script:rows -join ' / ')
      Check 'course file that cannot be replaced: not remembered as current' (-not ((Get-Content -Raw "$CourseDir\.metascience\kit-hashes.json") -match 'b\.py'))
      $lock.Close(); $lock = $null
      $script:rows = @(); Setup-CourseFolder
      Check 'course folder: then replaced, and the changed file stays' ([bool]($script:rows -match '^OK Course folder') -and (Get-Content "$CourseDir\check\b.py") -eq 'new' -and (Get-Content "$CourseDir\a.md") -eq 'mine') ($script:rows -join ' / ')
    } finally { if ($lock) { $lock.Close() }; if ((Split-Path -Leaf $w) -like 'ms-course-*') { Remove-Item -LiteralPath $w -Recurse -Force -ErrorAction SilentlyContinue } }
  }
} catch { Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally { foreach ($n in $saved.Keys) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) } }
"hardening.ps1: $pass passed, $fail failed"
if ($fail) { exit 1 }
