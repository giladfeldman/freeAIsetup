# Quarto in a folder with non-English letters when Windows keeps no short (8.3) name for it (d-5f0323). Quarto cannot
# make reports from such a folder (quarto-dev/quarto-cli#993); setup-windows.ps1 then puts a plain-letter alias (a
# junction) on PATH, in a folder of this account under ProgramData, and the uninstall removes the junction only.
# The short name is switched off here by a stand-in Plain-Path; ProgramData and the user PATH are stand-ins too, so
# nothing outside the test's own folder changes. With Quarto installed in C:\Program Files\Quarto, a report is also
# made through the alias (and, as the control, fails through the non-English folder).
#   powershell -ExecutionPolicy Bypass -File tests\quarto-alias.ps1 [-Root <folder holding setup-windows.ps1 and lib>]
# Exit code = number of failures.
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Continue'
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name  $detail"; $script:fail++ } }

function Lift($file, [string[]]$names) {
  $ast = [Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$null)
  $found = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in $names }, $true))
  return @{ text = ($found | ForEach-Object { $_.Extent.Text }) -join "`n"; names = @($found | ForEach-Object { $_.Name }) }
}
$work = Join-Path ([IO.Path]::GetTempPath()) ("ms-qalias-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
$realQuarto = 'C:\Program Files\Quarto'
$haveQuarto = Test-Path -LiteralPath (Join-Path $realQuarto 'bin\quarto.exe')
$qdir = Join-Path $work ('Jos' + [char]0xE9 + '_' + [char]0x6D4B + [char]0x8BD5 + '\Quarto')   # the non-English Quarto folder
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $qdir) | Out-Null
if ($haveQuarto) { New-Item -ItemType Junction -Path $qdir -Value $realQuarto | Out-Null }
else { New-Item -ItemType Directory -Force -Path (Join-Path $qdir 'bin') | Out-Null; Set-Content -LiteralPath (Join-Path $qdir 'bin\quarto.cmd') -Value '@echo off' -Encoding ASCII }
$qbin = Join-Path $qdir 'bin'
$pd = Join-Path $work 'ProgramData'; New-Item -ItemType Directory -Force -Path $pd | Out-Null

$s = Lift (Join-Path $Root 'setup-windows.ps1') 'Use-QuartoPlainPath', 'Plain-Alias', 'Own-PlainHome', 'Add-UserPath', 'Split-PathList', 'Record-Install', 'Log'
Check 'setup has Plain-Alias (a plain-letter alias when there is no short name)' ($s.names -contains 'Plain-Alias') ($s.names -join ',')
$stub = "function Plain-Path(`$d) { if (`"`$d`" -match '[^\x00-\x7F]') { `$null } else { `$d } }; function Has-Part(`$p) { `$p -eq 'quarto' }; function Have(`$c) { `$true }
function Get-UserPathRaw { `$global:up }; function Set-UserPathRaw(`$v) { `$global:up = `$v }; function Say(`$m) {}; function Warn(`$a, `$b) { `$global:warned += 1 }"
$state = Join-Path $work 'state'; New-Item -ItemType Directory -Force -Path $state | Out-Null
Set-Content -LiteralPath (Join-Path $state 'installed.tsv') -Value "quarto`tpath`t$qbin" -Encoding UTF8
$keepPath = $env:Path; $keepPd = $env:ProgramData
function Run-Setup {
  try {
    $env:Path = "$qbin;$keepPath"; $env:ProgramData = $pd
    & ([scriptblock]::Create("$($s.text)`n$stub`n`$StateDir = '$state'; `$LogFile = '$work\setup.log'; `$DryRun = `$false; `$script:RunStart = Get-Date
      `$global:warned = 0; `$global:up = 'C:\Other;$qbin'; Use-QuartoPlainPath; @(`$global:up, `$global:warned)"))
  } finally { $env:Path = $keepPath; $env:ProgramData = $keepPd }
}
$r = @(Run-Setup)
$parts = @("$($r[0])" -split ';')
$homes = @(Get-ChildItem -LiteralPath $pd -Directory -ErrorAction SilentlyContinue)
$link = if ($homes.Count -eq 1) { Join-Path $homes[0].FullName 'quarto' } else { '' }
$aliasBin = if ($link) { Join-Path $link 'bin' } else { '' }
Check 'one folder of this account under ProgramData, named metascience-<id>' ($homes.Count -eq 1 -and $homes[0].Name -match '^metascience-[0-9a-f]{8}$') "$($homes | ForEach-Object Name)"
$li = if ($link) { Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue }
Check 'the alias is a junction to the Quarto folder' ($li -and ($li.Attributes -band [IO.FileAttributes]::ReparsePoint) -and "$(@($li.Target)[0])".TrimEnd('\') -eq $qdir) "$link -> $(@($li.Target)[0])"
Check "user PATH: the alias's bin replaces the setup's non-English entry" ($aliasBin -and $parts -contains $aliasBin -and $parts -notcontains $qbin -and $parts -contains 'C:\Other') "$($r[0])"
Check 'the alias path has plain letters only' ($aliasBin -and $aliasBin -notmatch '[^\x00-\x7F]') $aliasBin
Check 'no warning when the alias works' ($r[1] -eq 0) "warned $($r[1])"
$tsv = @(Get-Content -LiteralPath (Join-Path $state 'installed.tsv') -Encoding UTF8)
Check 'recorded for the uninstall: the junction, its folder and the PATH entry' ($link -and $tsv -contains "quarto`tdir`t$link" -and $tsv -contains "quarto`tpathdir`t$($homes[0].FullName)" -and $tsv -contains "quarto`tpath`t$aliasBin") ($tsv -join ' | ')
if ($homes.Count -eq 1) {
  $acl = Get-Acl -LiteralPath $homes[0].FullName
  $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  $who = @($acl.Access | ForEach-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } | Sort-Object -Unique)
  $extra = @($who | Where-Object { $_ -notin $sid, 'S-1-5-18', 'S-1-5-32-544' })
  Check 'the folder: nothing inherited, only this account, SYSTEM and Administrators' ($acl.AreAccessRulesProtected -and $extra.Count -eq 0 -and $who -contains $sid) ($who -join ',')
} else { Check 'the folder: nothing inherited, only this account, SYSTEM and Administrators' $false 'no folder' }
$r2 = @(Run-Setup)
Check 'a second run keeps the same alias and PATH entry, once' (@("$($r2[0])" -split ';' | Where-Object { $_ -eq $aliasBin }).Count -eq 1 -and $r2[1] -eq 0) "$($r2[0])"

if ($haveQuarto -and $aliasBin) {   # a real report, through the alias and (control) through the non-English folder
  $doc = Join-Path $work 'doc'; New-Item -ItemType Directory -Force -Path $doc | Out-Null
  Set-Content -LiteralPath (Join-Path $doc 't.qmd') -Value "---`ntitle: t`n---`n`nHello.`n" -Encoding UTF8
  Push-Location $doc
  try {
    foreach ($c in @(@('alias', (Join-Path $aliasBin 'quarto.exe')), @('nonenglish', (Join-Path $qbin 'quarto.exe')))) {
      Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $doc 't.html')
      $null = & $c[1] render t.qmd --to html 2>&1
      Set-Variable -Name "made_$($c[0])" -Value (Test-Path (Join-Path $doc 't.html'))
    }
  } finally { Pop-Location }
  Check 'control: Quarto from the non-English folder makes no report' (-not $made_nonenglish)
  Check 'Quarto through the alias makes the report' $made_alias
} else { "SKIP real report (no Quarto in $realQuarto, or no alias made)" }

# the uninstall's Remove-Folder on the alias: removes the junction, never what it points at; also once the target is gone
$u = Lift (Join-Path $Root 'lib\uninstall-windows.ps1') 'Remove-Folder', 'Is-Link', 'Log', 'Remove-Later'
$ustub = "`$WaitPid = 0; `$PackDir = 'x:\none'; `$StateDir = 'x:\none'; `$LogFile = '$work\un.log'; `$Fake = `$false; `$script:Later = @()"
$t1 = Join-Path $work 'target1'; New-Item -ItemType Directory -Force -Path $t1 | Out-Null; Set-Content (Join-Path $t1 'keep.txt') 'x'
$j1 = Join-Path $work 'link1'; New-Item -ItemType Junction -Path $j1 -Value $t1 | Out-Null
$ok1 = & ([scriptblock]::Create("$($u.text)`n$ustub`nRemove-Folder '$j1'"))
Check 'uninstall: the alias goes, the folder it points at keeps its files' ($ok1 -and -not (Test-Path -LiteralPath $j1) -and (Test-Path (Join-Path $t1 'keep.txt')))
$t2 = Join-Path $work 'target2'; New-Item -ItemType Directory -Force -Path $t2 | Out-Null
$j2 = Join-Path $work 'link2'; New-Item -ItemType Junction -Path $j2 -Value $t2 | Out-Null
[IO.Directory]::Delete($t2)   # Quarto's own folder removed first: the alias now points at nothing
$ok2 = & ([scriptblock]::Create("$($u.text)`n$ustub`nRemove-Folder '$j2'"))
$left = $null -ne (Get-Item -LiteralPath $j2 -Force -ErrorAction SilentlyContinue)
Check 'uninstall: an alias whose Quarto is already gone is removed too' ($ok2 -and -not $left) "left=$left"
$un = Get-Content -Raw -LiteralPath (Join-Path $Root 'lib\uninstall-windows.ps1')
Check "uninstall: a 'dir' record that is a dangling link is not skipped as already gone" ($un -match "-not \(Test-Path -LiteralPath \`$t\) -and -not \(Is-Link \`$t\)")

# clean up: junctions first (so nothing is deleted through them)
foreach ($j in @($link, $qdir, $j1, $j2) | Where-Object { $_ }) { if ((Get-Item -LiteralPath $j -Force -ErrorAction SilentlyContinue).Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($j) } }
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
"$pass passed, $fail failed"
exit $fail
