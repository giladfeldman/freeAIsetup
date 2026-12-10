# Plain-Arg gives programs that lose non-English letters in their arguments (Windows' tar.exe, d-428c3c) a path in
# plain letters: Windows' short (8.3) name of the folder AND of the file itself (d-24b2a8: only the folder was
# shortened, so a file named with such letters kept them). Lifts Plain-Arg and Plain-Path from setup-windows.ps1.
#   powershell -ExecutionPolicy Bypass -File tests\plain-arg.ps1 [-Setup <setup-windows.ps1>]   (another copy = the old code)
# Needs short names on the TEMP drive (Windows' default for the system drive); without them every case is a SKIP.
param([string]$Setup = (Join-Path (Split-Path -Parent $PSScriptRoot) 'setup-windows.ps1'))
$ErrorActionPreference = 'Continue'
$pass = 0; $fail = 0; $skip = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }
$t = $null; $e = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($Setup, [ref]$t, [ref]$e)
foreach ($fn in 'Plain-Path', 'Plain-Arg') {
  $f = @($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $fn }, $true))
  if ($f.Count -eq 1) { . ([ScriptBlock]::Create($f[0].Extent.Text)) }
}
$accent = -join ([char[]](0x4A, 0x6F, 0x73, 0xE9))   # "Jose" with an accent, built from its letters so this file stays ASCII
$top = Join-Path ([IO.Path]::GetTempPath()) ("plainarg-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
  $plainDir = Join-Path $top 'plain'; $accDir = Join-Path $top "dir-$accent"
  New-Item -ItemType Directory -Force -Path $plainDir, $accDir | Out-Null
  $f1 = Join-Path $plainDir "$accent-data.zip"; $f2 = Join-Path $accDir "$accent-data.zip"; $f3 = Join-Path $accDir 'data.zip'
  foreach ($f in $f1, $f2, $f3) { [IO.File]::WriteAllText($f, 'x') }
  $fso = New-Object -ComObject Scripting.FileSystemObject
  if ($fso.GetFile($f1).ShortPath -match '[^\x00-\x7F]' -or $fso.GetFile($f1).ShortName -eq (Split-Path -Leaf $f1)) {
    "SKIP this drive keeps no short (8.3) names, so nothing can be shortened here"; $skip++
  } else {
    Check 'Plain-Arg was found in the setup' ([bool](Get-Command Plain-Arg -ErrorAction SilentlyContinue))
    foreach ($c in @(@('a file with such letters in a plain folder', $f1), @('a file with such letters in such a folder', $f2),
                     @('a plain file in a folder with such letters', $f3))) {
      $r = Plain-Arg $c[1]
      Check "$($c[0]): plain letters only" ("$r" -notmatch '[^\x00-\x7F]') "got $r"
      Check "$($c[0]): still the same file" ((Test-Path -LiteralPath $r) -and [IO.File]::ReadAllText($r) -eq 'x') "got $r"
    }
    Check 'a plain path comes back as it is' ((Plain-Arg (Join-Path $plainDir 'x.zip')) -eq (Join-Path $plainDir 'x.zip'))
    Check 'a folder with such letters: its short name' ("$(Plain-Arg $accDir)" -notmatch '[^\x00-\x7F]') "got $(Plain-Arg $accDir)"
  }
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  Remove-Item -Recurse -Force -LiteralPath $top -ErrorAction SilentlyContinue
}
"RESULT pass=$pass fail=$fail skip=$skip"
exit $fail
