# The settings folder of an optional AI skill (article-finder, consult) is recorded for the uninstall only when this
# setup's install worked and the folder was not there before: a different skill of that name keeps its own settings.
# Offline, seconds; a throw-away folder.   powershell -ExecutionPolicy Bypass -File tests\skill-records.ps1 [setup-windows.ps1]
param([string]$Setup = (Join-Path (Split-Path -Parent $PSScriptRoot) 'setup-windows.ps1'))
$W = Join-Path $env:TEMP ('ms-skillrec-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $W | Out-Null
$script:pass = 0; $script:bad = 0; $old = $env:USERPROFILE, $env:APPDATA
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $Setup), [ref]$null, [ref]$null)
$src = (@('AF-Dirs', 'Consult-Dirs', 'Install-ArticleFinder', 'Install-Consult') | ForEach-Object { $n = $_
    $ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true)[0].Extent.Text }) -join "`n"
function One($part, $name, $fn, $code, $had, $want) {
  $h = Join-Path $W ([guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path (Join-Path $h 'roaming') | Out-Null
  if ($had) { New-Item -ItemType Directory -Path (Join-Path $h "roaming\$name") | Out-Null }
  $env:USERPROFILE = $h; $env:APPDATA = Join-Path $h 'roaming'
  $got = & { $DryRun = $false; $LogFile = 'x'; $script:Blocked = @(); $PartInfo = @{ $part = @{ name = $name } }; $rec = New-Object System.Collections.ArrayList
    function Step { }; function Skip { }; function Ok { }; function Warn { }; function Fail { }; function Say { }; function Have { $true }
    function Has-Part($p) { $p -eq $part }; function Py { $code }; function Record-Install($p, $k, $t) { [void]$rec.Add("$p $k $(Split-Path -Leaf $t)") }
    . ([scriptblock]::Create($src)); & $fn; $rec -join ', ' }
  if ("$got" -eq $want) { $script:pass++; "PASS $name, install exit $code, settings there before: $had" } else { $script:bad++; "FAIL $name, install exit $code, settings there before: ${had}: got [$got], want [$want]" }
}
try {
  foreach ($s in @(, @('articles', 'article-finder', 'Install-ArticleFinder')) + @(, @('consult', 'consult', 'Install-Consult'))) {
    One $s[0] $s[1] $s[2] 0 $false "$($s[0]) dir $($s[1])"; One $s[0] $s[1] $s[2] 0 $true ''; One $s[0] $s[1] $s[2] 1 $false ''; One $s[0] $s[1] $s[2] 3 $false ''
  }
  One 'consult' 'consult' 'Install-Consult' 4 $false 'consult dir consult'
} finally { $env:USERPROFILE, $env:APPDATA = $old; if ((Split-Path -Leaf $W) -like 'ms-skillrec-*') { Remove-Item -LiteralPath $W -Recurse -Force } }
"RESULT pass=$script:pass fail=$script:bad"; exit $script:bad
