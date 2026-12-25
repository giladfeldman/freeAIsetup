# The settings folder of an optional AI skill (article-finder, consult) is recorded for the uninstall only when this
# run made a skill folder and the settings were not there before: a different skill of that name, or one the student
# installed, keeps its settings. Exit 3 with a new folder: another assistant's folder held a different skill.
# Offline, seconds; a throw-away folder.   powershell -ExecutionPolicy Bypass -File tests\skill-records.ps1 [setup-windows.ps1]
param([string]$Setup = (Join-Path (Split-Path -Parent $PSScriptRoot) 'setup-windows.ps1'))
$W = Join-Path $env:TEMP ('ms-skillrec-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $W | Out-Null
$script:pass = 0; $script:bad = 0; $old = $env:USERPROFILE, $env:APPDATA
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $Setup), [ref]$null, [ref]$null)
$src = (@('AF-Dirs', 'Consult-Dirs', 'Install-ArticleFinder', 'Install-Consult') | ForEach-Object { $n = $_
    $ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true)[0].Extent.Text }) -join "`n"
function One($part, $name, $fn, $code, $had, $folder, $want) {   # $folder: made (by this run), there (before) or none
  $h = Join-Path $W ([guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path (Join-Path $h 'roaming') | Out-Null
  $sk = Join-Path $h ".agents\skills\$name"
  if ($had) { New-Item -ItemType Directory -Path (Join-Path $h "roaming\$name") | Out-Null }
  if ($folder -eq 'there') { New-Item -ItemType Directory -Path $sk -Force | Out-Null }
  $env:USERPROFILE = $h; $env:APPDATA = Join-Path $h 'roaming'
  $got = & { $DryRun = $false; $LogFile = 'x'; $script:Blocked = @(); $PartInfo = @{ $part = @{ name = $name } }; $rec = New-Object System.Collections.ArrayList
    function Step { }; function Skip { }; function Ok { }; function Warn { }; function Fail { }; function Say { }; function Have { $true }
    function Has-Part($p) { $p -eq $part }; function Py { if ($folder -eq 'made') { New-Item -ItemType Directory -Path $sk -Force | Out-Null }; $code }
    function Record-Install($p, $k, $t) { [void]$rec.Add("$p $k $($t.Substring($h.Length + 1))") }
    . ([scriptblock]::Create($src)); & $fn; $rec -join ', ' }
  $case = "$name, install exit $code, settings there before $had, folder $folder"
  if ("$got" -eq $want) { $script:pass++; "PASS $case" } else { $script:bad++; "FAIL ${case}: got [$got], want [$want]" }
}
try {
  foreach ($s in @(, @('articles', 'article-finder', 'Install-ArticleFinder')) + @(, @('consult', 'consult', 'Install-Consult'))) {
    $p, $n, $f = $s; $k = "$p dir .agents\skills\$n"; $c = "$p dir roaming\$n"
    One $p $n $f 0 $false 'made' "$k, $c"; One $p $n $f 0 $true 'made' $k; One $p $n $f 0 $false 'there' ''; One $p $n $f 1 $false 'none' ''
    One $p $n $f 3 $false 'there' ''; One $p $n $f 3 $false 'made' "$k, $c"; One $p $n $f 3 $true 'made' $k
  }
  One 'consult' 'consult' 'Install-Consult' 4 $false 'made' 'consult dir .agents\skills\consult, consult dir roaming\consult'
} finally { $env:USERPROFILE, $env:APPDATA = $old; if ((Split-Path -Leaf $W) -like 'ms-skillrec-*') { Remove-Item -LiteralPath $W -Recurse -Force } }
"RESULT pass=$script:pass fail=$script:bad"; exit $script:bad
