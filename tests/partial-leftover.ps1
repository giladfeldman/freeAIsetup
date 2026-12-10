# A half-finished program folder left by an EARLIER failed run of this setup counts as the setup's, so a new failure
# records it and the uninstall removes it (d-37c8cf). A folder holding the finished program, or any folder found on
# this computer's first run of the setup, stays the student's. Offline; scratch folders only.
#   powershell -ExecutionPolicy Bypass -File tests\partial-leftover.ps1 [-Root <folder with setup-windows.ps1>]
param([string]$Root = '')
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }
$work = Join-Path $env:TEMP ("ms-partial-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }
try {
  $src = Join-Path $Root 'setup-windows.ps1'
  $text = Get-Content -Raw -LiteralPath $src
  $ast = [Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
  $def = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Was-There' }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
  Check 'the setup defines Was-There' ([bool]$def)
  # every direct install whose failure records its folder asks Was-There, with the program file that marks it finished
  foreach ($site in @(@('Quarto zip', "Was-There \`$dest 'bin\\quarto\.exe'", 2), @('RStudio zip', "Was-There \`$dest 'rstudio\.exe'", 1),
                      @('MinGit zip', "Was-There \`$dest 'cmd\\git\.exe'", 1), @('VS Code installer', "Was-There \`$dir 'bin\\code\.cmd'", 1),
                      @('R installer', "Was-There \`$dir 'bin\\Rscript\.exe'", 1))) {
    $n = ([regex]::Matches($text, $site[1])).Count
    Check "$($site[0]): asks Was-There ($($site[2]) place(s))" ($n -eq $site[2]) "found $n"
  }
  Check 'no direct install sets $had from the folder alone any more' (-not ($text -match '\$had = Test-Path -LiteralPath \$(dest|dir)\s*$' -or $text -match '(?m)\$had = Test-Path -LiteralPath \$(dest|dir)\r?$'))
  if ($def) {
    New-Item -ItemType Directory -Force -Path "$work\half\bin", "$work\done\bin" | Out-Null
    Set-Content -LiteralPath "$work\done\bin\quarto.exe" -Value 'x'
    $f = [scriptblock]::Create("$def`nfunction Log(`$m) {}`n`$script:RunMode = `$args[0]; Was-There `$args[1] 'bin\quarto.exe'")
    Check 'rerun: a half-finished folder is not counted as there before' (-not (& $f 'rerun' "$work\half"))
    Check 'update run: a half-finished folder is not counted as there before' (-not (& $f 'update' "$work\half"))
    Check 'rerun: a folder with the finished program was there before' (& $f 'rerun' "$work\done")
    Check 'first run: any folder found was there before (the student''s)' (& $f 'first' "$work\half")
    Check 'a missing folder was not there before' (-not (& $f 'rerun' "$work\nothing"))
  }
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"RESULT pass=$pass fail=$fail"
