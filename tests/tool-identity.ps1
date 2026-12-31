# A command name alone can belong to another program (d-adf45b; VS Code's "code" was taken by another editor, d-b3f7bf).
# Tested as a class: every tool the Windows setup takes as "already installed" by its command name (node, gh, codex,
# vercel, neonctl, railway, claude, vibe), each as the real tool (its real --version answer, read 2026-12-03) and as another
# program with that name (a .cmd stand-in first on PATH). The real one stays "already installed"; the other is named in
# a WARN and nothing is added. Nothing real is installed. Run: powershell -ExecutionPolicy Bypass -File tests\tool-identity.ps1 [<setup-windows.ps1>]
param([string]$Setup = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Setup) { $Setup = Join-Path $root 'setup-windows.ps1' }
$work = Join-Path $env:TEMP ("ms-toolid-{0}" -f [guid]::NewGuid())
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }

$tokens = $null; $errs = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($Setup, [ref]$tokens, [ref]$errs)
$want = 'Have', 'Is-Tool', 'Not-Tool', 'Install-GhCli', 'Install-NpmTools', 'Install-Vibe', 'Find-Tool', 'Is-VSCodeCli'
$def = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in $want }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
$ids = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.AssignmentStatementAst] -and $a.Left.Extent.Text -eq '$ToolIds' }, $true))
if ($ids.Count) { $def += "`n" + $ids[0].Extent.Text }
$stubs = @'
$script:Said = New-Object System.Collections.ArrayList
function Ok($n, $m) { [void]$script:Said.Add("OK ${n}: $m") }
function Warn($n, $m) { [void]$script:Said.Add("WARN ${n}: $m") }
function Fail($n, $m) { [void]$script:Said.Add("FAIL ${n}: $m") }
function Say($m) { [void]$script:Said.Add("SAY $m") }
function Log($m) { Add-Content -LiteralPath $LogFile -Value $m }
function Node-Version { [version]'22.23.5' }
function Run-Native { [void]$script:Said.Add("RUN $args"); 1 }
function Npm-Install($part, $pkgs) { [void]$script:Said.Add("NPM $pkgs"); $true }
function Record-Install { [void]$script:Said.Add("RECORD $args") }
function Add-UserPath { [void]$script:Said.Add("PATH $args") }
$DryRun = $false; $script:Blocked = @(); $GhVersion = '2.94.0'
function Download($u, $d) { [void]$script:Said.Add("DOWNLOAD $u"); $false }
'@
$real = @{ node = @('v22.23.5'); gh = @('gh version 2.94.0 (2026-06-10)', 'https://github.com/cli/cli/releases/tag/v2.94.0')
           codex = @('codex-cli 0.173.0'); vercel = @('Vercel CLI 58.0.0', '58.0.0'); neonctl = @('2.28.0')
           railway = @('railway 5.23.1'); claude = @('2.1.330 (Claude Code)'); vibe = @('vibe 3.2.7') }
$names = @{ node = 'Node.js'; gh = 'GitHub CLI'; codex = 'Codex'; vercel = 'Vercel'; neonctl = 'Neon'; railway = 'Railway'; claude = 'Claude Code'; vibe = 'Mistral Vibe' }
$save = @{ PATH = $env:PATH; PF = $env:ProgramFiles; PF86 = ${env:ProgramFiles(x86)}; LA = $env:LOCALAPPDATA }
try {
  function Run-Case($t, $kind) {
    $bin = Join-Path $work "bin-$t-$kind"; New-Item -ItemType Directory -Force -Path $bin | Out-Null
    $lines = if ($kind -eq 'real') { $real[$t] } elseif ($kind -eq 'notice') { @('Update available 1.0 -> 2.0') + $real[$t] } else { @("usage: $t [-h] host port") }
    Set-Content -LiteralPath (Join-Path $bin "$t.cmd") -Value (@('@echo off') + @($lines | ForEach-Object { "echo $($_ -replace '([()<>|&])', '^$1')" }) + @('exit /b 0')) -Encoding Ascii
    # an empty Program Files and LOCALAPPDATA, so the tool's own folders hold nothing on this computer
    $empty = Join-Path $work 'empty'; New-Item -ItemType Directory -Force -Path $empty | Out-Null
    $env:PATH = "$bin;$env:SystemRoot\System32;$env:SystemRoot"; $env:ProgramFiles = $empty; ${env:ProgramFiles(x86)} = $empty; $env:LOCALAPPDATA = $empty
    $sb = [scriptblock]::Create("$def`n$stubs`n`$LogFile = '$work\log.txt'`n" + $(switch ($t) {
      'gh'   { 'Install-GhCli' }
      'vibe' { 'Install-Vibe' }
      'node' { "`$f = Find-Tool @{ name = 'Node.js'; cmd = 'node'; exe = 'node.exe'; dirs = @('nodejs'); id = 'OpenJS.NodeJS.LTS' }; if (`$f) { Ok 'Node.js' 'already installed' } else { [void]`$script:Said.Add('NOT FOUND Node.js') }" }
      default { "Install-NpmTools 'web' @(@{ pkg = 'pkg@1'; cmd = '$t'; name = '$($names[$t])' }) '20.19.0'" }
    }) + "`n`$script:Said")
    $out = @(& $sb) -join ' | '
    $env:PATH = $save.PATH; $env:ProgramFiles = $save.PF; ${env:ProgramFiles(x86)} = $save.PF86; $env:LOCALAPPDATA = $save.LA
    $out
  }
  foreach ($t in 'node', 'gh', 'codex', 'vercel', 'neonctl', 'railway', 'claude', 'vibe') {
    $o = Run-Case $t 'real'
    Check "$t, the real one: already installed" ($o -match 'OK [^|]*already installed') "said: $o"
    $o = Run-Case $t 'other'
    $okOther = if ($t -eq 'node') { $o -match 'NOT FOUND' -and $o -notmatch 'already installed' }   # Find-Tool goes on to Node.js's own folders
               else { $o -match 'WARN [^|]*not ' -and $o -notmatch 'already installed|NPM |RUN |DOWNLOAD' }
    Check "$t, another program with that name: not 'already installed', nothing added over it" $okOther "said: $o"
  }
  # Mistral Vibe 2.x puts its Python and folder before its name (read 2026-12-23); a word that only ends in "vibe" is not it
  foreach ($c in @('real', 'python.exe C:\Users\a\.local\bin\vibe 2.24.0'), @('real', 'vibe.exe 2.24.0'), @('other', 'goodvibe 1.0.0'), @('other', 'vibe player 1.0.0'), @('other', 'my vibe 1.2.3'), @('other', 'vibe 3.2.7 or later is needed')) {
    $was = $real['vibe']; $real['vibe'] = @($c[1]); $o = Run-Case 'vibe' 'real'; $real['vibe'] = $was
    Check "vibe answering '$($c[1])': $($c[0])" $(if ($c[0] -eq 'real') { $o -match 'already installed' } else { $o -match 'WARN' -and $o -notmatch 'already installed' }) "said: $o"
  }
  $o = Run-Case 'railway' 'notice'
  Check 'a notice line before the version: still the real tool' ($o -match 'OK [^|]*already installed') "said: $o"
  Check 'the log names the other program and what it said' ((Test-Path "$work\log.txt") -and (Get-Content "$work\log.txt" -Raw) -match "not gh itself: 'gh --version' said 'usage: gh")
  # the size estimate never counts another program with a tool's name as that tool (d-d6c02f)
  $gbDef = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Part-Gb' }, $true))[0].Extent.Text
  foreach ($c in @(@('codex', 'codex'), @('claude', 'claude'), @('vibe', 'vibe'), @('web', 'gh'))) {
    $part = $c[0]; $cmd = $c[1]
    $bin = Join-Path $work "gb-$part"; New-Item -ItemType Directory -Force -Path $bin | Out-Null
    Set-Content -LiteralPath (Join-Path $bin "$cmd.cmd") -Value "@echo usage: $cmd [-h] host port" -Encoding ASCII
    $env:PATH = "$bin;$env:SystemRoot\System32"
    function Find-CurrentR { $null }; function Tool-Def($n) { $null }; function AF-Dirs { @() }; function Consult-Dirs { @() }   # Part-Gb's other parts, not used here
    $g = & { $LogFile = "$work\log.txt"; $PartInfo = @{ $part = @{ gb = 0.5 } }; $WebTools = @()
             . ([ScriptBlock]::Create($def + "`n" + $stubs + "`n" + $gbDef)); Part-Gb $part }
    $env:PATH = $save.PATH
    Check "size estimate: another program called $cmd does not count as the $part part" ($g -eq 0.5) "Part-Gb said $g"
  }
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  $env:PATH = $save.PATH; $env:ProgramFiles = $save.PF; ${env:ProgramFiles(x86)} = $save.PF86; $env:LOCALAPPDATA = $save.LA
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"tool-identity.ps1: $pass passed, $fail failed"
if ($fail) { exit 1 }
