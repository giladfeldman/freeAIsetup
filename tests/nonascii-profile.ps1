# A Windows account whose name has non-English letters (production report 2026-11-30: a Chinese account name; d-9805b8,
# d-428c3c). No second account is made: this test points the profile folders (USERPROFILE, HOME, LOCALAPPDATA, APPDATA,
# TEMP, TMP) at a new folder named with Chinese letters and runs, inside it, each tool the setup installs on the paths
# the setup uses. Programs that ask Windows for the profile folder directly (not through these variables) still see the
# real one; the student's own report covers those (every tool's --version, Python step, R step ran in such an account).
#   powershell -ExecutionPolicy Bypass -File tests\nonascii-profile.ps1 [-Root <folder>] [-RBin <R bin folder>] [-QuartoZip <quarto-win.zip>]
# Needs R (4.5 or later: CRAN's languageserver for older R is an older version without the bug) and internet (CRAN
# packages, about 40 MB; Quarto's zip, 140 MB, kept in TEMP for the next run unless -QuartoZip names one). Changes
# nothing outside its own folder: the PATH changes it tests are made on a stand-in, not on this account's PATH.
# Exit code = number of failures. Sets MS_NO_COUNT=1: nothing reaches the setup's log box.
# -AsciiControl runs the same steps in a folder with an English name: a step that fails there too is not about the name.
# -Only r | quarto | tools runs one part (each about a minute).
param([string]$Root = (Split-Path -Parent $PSScriptRoot), [string]$RBin = '', [string]$QuartoZip = '',
      [ValidateSet('all', 'r', 'quarto', 'tools')][string]$Only = 'all', [switch]$AsciiControl)
function Want($p) { $Only -eq 'all' -or $Only -eq $p }
$ErrorActionPreference = 'Continue'   # PowerShell 5.1 turns a program's progress notes on its error stream into a stop under 'Stop'; every result is judged by Check
$pass = 0; $fail = 0
function Check($name, $ok, $detail = '') { if ($ok) { $script:pass++; "PASS $name" } else { $script:fail++; "FAIL $name  $detail" } }
$env:MS_NO_COUNT = '1'
if (-not $RBin) {   # the newest R on this computer
  $RBin = @(Get-ChildItem -Directory -Path "$env:LOCALAPPDATA\Programs\R\R-*", "$env:ProgramFiles\R\R-*" -ErrorAction SilentlyContinue |
    Sort-Object { [version]($_.Name -replace '^R-', '') } | Select-Object -Last 1 | ForEach-Object { Join-Path $_.FullName 'bin' })[0]
}
if (-not $RBin -or -not (Test-Path -LiteralPath (Join-Path $RBin 'Rscript.exe'))) { "FAIL no R found"; exit 1 }
if ((Want 'quarto') -and -not $QuartoZip) {   # the Quarto the setup's direct route installs (version of the 2026-11-30 report)
  $QuartoZip = Join-Path ([IO.Path]::GetTempPath()) 'ms-test-quarto-1.11.9-win.zip'
  # kept between runs, so only a whole file (Quarto's published SHA-256) is used: a cut-off download was kept once and
  # failed two checks that had nothing to do with the setup (2026-12-24); curl goes on where a download stopped
  $sum = 'eda220a2f39c392f622049de013ddf7b4dfdf019ba877f251be14ce43e5734d1'
  $good = { (Test-Path -LiteralPath $QuartoZip) -and (Get-FileHash -LiteralPath $QuartoZip -Algorithm SHA256).Hash -eq $sum }
  if (-not (& $good)) {
    Remove-Item -LiteralPath $QuartoZip -Force -ErrorAction SilentlyContinue
    foreach ($try in 1..8) {
      & "$env:SystemRoot\System32\curl.exe" -fsSL -C - -m 900 -o $QuartoZip 'https://github.com/quarto-dev/quarto-cli/releases/download/v1.11.9/quarto-1.11.9-win.zip'
      if ($LASTEXITCODE -eq 0) { break }; Start-Sleep -Seconds 3
    }
    if (-not (& $good)) { "FAIL Quarto for the test could not be downloaded whole (nothing was tested)"; exit 1 }
  }
}
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}   # as setup-windows.ps1 does: read programs' output as UTF-8
$name = -join ([char[]](0x6D4B, 0x8BD5, 0x7528, 0x6237))   # a Chinese name, built from its letters so this file stays ASCII
$enc = [Text.Encoding]::Default   # Windows' character set for programs that are not Unicode (code page 936 on a Chinese Windows)
if ($enc.GetString($enc.GetBytes($name)) -ne $name) {   # a Chinese name on, say, an English Windows: Pandoc cannot open such paths (d-b27948);
  $name = -join ([char[]](0x4A, 0x6F, 0x73, 0xE9, 0x5F, 0x4D, 0xFC, 0x6C, 0x6C, 0x65, 0x72))   # so use letters this Windows has, as a student's own name would
  "NOTE code page $($enc.CodePage) has no Chinese letters: the profile is named with accented letters instead"
}
if ($AsciiControl) { $name = 'testuser' }
$top = Join-Path ([IO.Path]::GetTempPath()) ("nonascii-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$prof = Join-Path $top $name
$keep = @{}
foreach ($v in 'USERPROFILE', 'HOME', 'LOCALAPPDATA', 'APPDATA', 'TEMP', 'TMP', 'R_LIBS_USER', 'PATH') { $keep[$v] = [Environment]::GetEnvironmentVariable($v) }
try {
  $env:USERPROFILE = $prof; $env:HOME = $prof
  $env:LOCALAPPDATA = "$prof\AppData\Local"; $env:APPDATA = "$prof\AppData\Roaming"
  $env:TEMP = "$prof\AppData\Local\Temp"; $env:TMP = $env:TEMP
  Remove-Item Env:\R_LIBS_USER -ErrorAction SilentlyContinue   # R's own default: under LOCALAPPDATA, as for a student
  foreach ($d in $env:TEMP, $env:APPDATA) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  $env:PATH = "$RBin;$($keep['PATH'] -replace '[^;]*Quarto[^;]*;?', '')"   # no other Quarto on PATH
  if (-not $AsciiControl) { Check 'the profile folder has non-English letters' ($env:LOCALAPPDATA -match '[^\x00-\x7F]') }

  # ---- R: the library under the profile, as R sets it up
  $lib = ((& Rscript -e "cat(Sys.getenv('R_LIBS_USER'))") 2>$null | Out-String).Trim()
  Check "R's library is under the profile" ($lib -like "*$name*") $lib
  New-Item -ItemType Directory -Force -Path $lib | Out-Null
  $tmpd = ((& Rscript -e "cat(tempdir())") 2>$null | Out-String).Trim()
  Check "R's temp folder is under the profile" ($tmpd -like "*$name*") $tmpd
  $pk = @(); if (Want 'r') { $pk += 'languageserver' }; if (Want 'quarto') { $pk += 'rmarkdown', 'knitr' }
  # R's own messages are kept: a failed install (2 of 3 full runs on 2026-12-10, none since) showed no reason
  $io = ''
  if ($pk) { $io = ((& Rscript -e "install.packages(c('$($pk -join "','")'), lib = Sys.getenv('R_LIBS_USER'), repos = 'https://cloud.r-project.org', type = 'binary', quiet = TRUE)") 2>&1 | Out-String).Trim() }
  $why = if ($io) { " | install said: $($io.Substring([Math]::Max(0, $io.Length - 600)))" } else { '' }
  if (Want 'r') {
    $rv = ((& Rscript -e "cat(as.character(getRversion() >= '4.5'), as.character(packageVersion('languageserver')))") 2>$null | Out-String).Trim()
    Check 'languageserver installed' ($rv -match '\d') "$rv$why"
  }
  if (Want 'quarto') {
    $loads = ((& Rscript -e "cat(requireNamespace('rmarkdown', quietly = TRUE))") 2>$null | Out-String).Trim()
    Check 'rmarkdown loads from the profile library' ($loads -eq 'TRUE') "$loads$why"
  }

  # ---- the setup's R package step (setup-windows.ps1 Install-RPackages, lifted): a package bug that installing
  #      again cannot fix is no setup failure (d-9805b8); the course packages still count
  $t = $null; $e = $null
  $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'setup-windows.ps1'), [ref]$t, [ref]$e)
  foreach ($fn in 'Install-RPackages', 'LS-PathBug', 'Plain-Path', 'Plain-Alias', 'Own-PlainHome', 'Plain-Arg', 'Use-QuartoPlainPath', 'Use-PlainTemp', 'Add-UserPath', 'Split-PathList') {
    $f = $ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $fn }, $true)
    if ($f.Count -eq 1) { Invoke-Expression ($f[0].Extent.Text -replace '^\s*function\s+', 'function global:') }
  }
  $global:rows = New-Object System.Collections.ArrayList
  function global:Row($s, $i, $d) { [void]$global:rows.Add("$s|$i|$d") }
  function global:Ok($i, $d = '') { Row 'OK' $i $d }; function global:Warn($i, $d = '') { Row 'WARN' $i $d }
  function global:Fail($i, $d = '') { Row 'FAIL' $i $d }; function global:Skip($i, $d = '') { Row 'SKIP' $i $d }
  function global:Step($x) {}; function global:Say($x) {}; function global:Log($x) {}; function global:Record-Install {}
  function global:Has-Part($p) { $true }; function global:Have($n) { [bool](Get-Command $n -ErrorAction SilentlyContinue) }
  function global:Run-Native($exe, $a, $s) { & $exe @($a | ForEach-Object { $_.Trim('"') }) 2>&1 | Out-Null; $LASTEXITCODE }
  $global:DryRun = $false; $global:RPackages = 'jsonlite'; $script:Cran = 'https://cloud.r-project.org'; $script:RunStart = Get-Date
  # this account's PATH, stood in: the test never changes the real one
  $global:UserPath = ''
  function global:Get-UserPathRaw { $global:UserPath }; function global:Set-UserPathRaw([string]$v) { $global:UserPath = $v }
  $global:UserEnv = @{ TEMP = $env:TEMP; TMP = $env:TMP }   # this account's TEMP and TMP, stood in too
  function global:Get-UserEnvRaw([string]$n) { $global:UserEnv[$n] }; function global:Set-UserEnvRaw([string]$n, [string]$v) { $global:UserEnv[$n] = $v }
  if (Want 'r') {
  Install-RPackages
  $ls = ((& Rscript -e "cat(tryCatch({ loadNamespace('languageserver'); 'LOADS' }, error = function(e) conditionMessage(e)))") 2>$null | Out-String).Trim()
  if ($ls -eq 'LOADS') {
    Check 'R package step: languageserver loads here, all ready' (@($global:rows) -contains 'OK|R packages|2 packages ready') ($global:rows -join ' ; ')
  } else {
    Check 'languageserver fails for the known reason (its path sort)' ($ls -match 'Character encoding must be UTF-8') $ls
    Check 'R package step: no FAIL for a package bug that installing again cannot fix' (-not ($global:rows -match '^FAIL')) ($global:rows -join ' ; ')
    Check 'R package step: the course packages are counted, languageserver is not' (@($global:rows) -contains 'OK|R packages|1 packages ready') ($global:rows -join ' ; ')
  }

  # ---- the course check's "R in VS Code" row (lib/course_setup.py), from the real probe
  $py = @"
import sys; sys.path.insert(0, r'$Root\lib')
import course_setup as c
code, out = c.sh(['Rscript', '-e', c.LS_PROBE], timeout=120)
row = c.languageserver_row(out, 'install-windows.cmd')
print('NONE' if row is None else row[0] + '|' + row[2])
"@
  $pyf = Join-Path $top 'row.py'; [IO.File]::WriteAllText($pyf, $py)
  $env:PYTHONIOENCODING = 'utf-8'
  $row = ((& uv run --no-project --python 3.12 --quiet python $pyf) 2>&1 | Out-String).Trim()
  if ($ls -eq 'LOADS') { Check 'check row: none when languageserver loads' ($row -eq 'NONE') $row }
  else { Check 'check row: names the cause and does not say "run again"' ($row -match '^WARN\|.*non-English' -and $row -notmatch 'again') $row }
  }

  # ---- Quarto installed for this account, as the setup's direct route does (its zip unpacked with Windows' tar.exe
  #      into LOCALAPPDATA\Programs\Quarto, Expand-Archive if tar fails), then put on PATH and asked to render the
  #      check report (R inside Quarto) in a course folder under the profile (d-428c3c)
  if (Want 'quarto') {
  $zip =Join-Path $env:TEMP 'quarto-win.zip'; Copy-Item -LiteralPath $QuartoZip -Destination $zip
  $dest = Join-Path $env:LOCALAPPDATA 'Programs\Quarto'; New-Item -ItemType Directory -Force -Path $dest | Out-Null
  $pa = if (Get-Command Plain-Arg -ErrorAction SilentlyContinue) { { param($x) Plain-Arg $x } } else { { param($x) $x } }
  & "$env:SystemRoot\System32\tar.exe" -xf (& $pa $zip) -C (& $pa $dest) 2>&1 | Out-Null
  Check "Windows' tar.exe unpacks Quarto into the profile (the setup's route)" ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath "$dest\bin\quarto.exe")) "exit $LASTEXITCODE"
  if (-not (Test-Path -LiteralPath "$dest\bin\quarto.exe")) {   # the setup then uses Expand-Archive; .NET's unzip is the same, faster
    Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
  }
  $sig = Get-AuthenticodeSignature -LiteralPath "$dest\bin\quarto.exe"
  Check 'signature check works on a file under the profile' ("$($sig.Status)" -eq 'Valid') "$($sig.Status)"
  $global:UserPath = "$dest\bin"; $env:PATH = "$dest\bin;$env:PATH"   # as Add-UserPath left it
  # and as Add-UserPath recorded it: the setup's own PATH entry, which Use-QuartoPlainPath replaces (d-5beaa1)
  $global:StateDir = Join-Path $top 'state'; New-Item -ItemType Directory -Force -Path $global:StateDir | Out-Null
  [IO.File]::WriteAllText((Join-Path $global:StateDir 'installed.tsv'), "quarto`tpath`t$dest\bin`r`n", (New-Object Text.UTF8Encoding $false))
  $Error.Clear()   # a lifted step that fails on something the test did not set up prints an error and goes on (d-1c5377)
  if (Get-Command Use-QuartoPlainPath -ErrorAction SilentlyContinue) { Use-QuartoPlainPath }
  if (Get-Command Use-PlainTemp -ErrorAction SilentlyContinue) { Use-PlainTemp }   # Quarto cannot work in a temporary folder with such letters either
  Check 'the setup steps for Quarto and TEMP ran without a PowerShell error' ($Error.Count -eq 0) (($Error | ForEach-Object { "$_" }) -join ' | ')
  Check 'the temporary folder is named in plain letters, for this account too' ($env:TEMP -notmatch '[^\x00-\x7F]' -and "$($global:UserEnv['TEMP'])" -notmatch '[^\x00-\x7F]') "$env:TEMP | $($global:UserEnv['TEMP'])"
  $q = (Get-Command quarto).Source
  Check "PATH's Quarto is named in plain letters" ($q -notmatch '[^\x00-\x7F]') $q
  Check "this account's PATH holds that name, and not the long one" ($global:UserPath -notmatch '[^\x00-\x7F]' -and $global:UserPath -match 'bin') $global:UserPath
  $chk = Join-Path $prof 'MetaScience\check'
  New-Item -ItemType Directory -Force -Path (Join-Path $chk 'out') | Out-Null
  Copy-Item -LiteralPath (Join-Path $Root 'course-kit\check\report.qmd') -Destination $chk
  [IO.File]::WriteAllText((Join-Path $chk 'out\extract.csv'), "field,value`nsample_size,412`n")
  Push-Location -LiteralPath $chk
  try {
    $o = (& quarto render report.qmd) 2>&1 | Out-String; $o = $o.Substring([Math]::Max(0, $o.Length - 1500))
    $html = if (Test-Path -LiteralPath 'report.html') { [IO.File]::ReadAllText((Join-Path $chk 'report.html')) } else { '' }
    Check 'Quarto (installed under the profile) renders the check report' ($LASTEXITCODE -eq 0 -and $html -match '412') "exit $LASTEXITCODE $o"
  } finally { Pop-Location }
  }

  if (Want 'tools') {
  # ---- Git: a repository and a commit under the profile, its settings in the profile's home
  $g = Join-Path $prof 'repo'; New-Item -ItemType Directory -Force -Path $g | Out-Null
  & git -C $g init -q 2>&1 | Out-Null; [IO.File]::WriteAllText((Join-Path $g 'a.txt'), 'x')
  & git config --global user.name 'Test' 2>&1 | Out-Null; & git config --global user.email 'test@example.invalid' 2>&1 | Out-Null
  & git -C $g add a.txt 2>&1 | Out-Null; & git -C $g commit -q -m t 2>&1 | Out-Null
  Check 'Git commits under the profile' ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath (Join-Path $prof '.gitconfig'))) "exit $LASTEXITCODE"

  # ---- npm: the website tools' install route (a prefix folder and a download cache, both under the profile)
  $npm = (Get-Command npm.cmd -ErrorAction SilentlyContinue).Source
  if ($npm) {
    $pre = Join-Path $env:LOCALAPPDATA 'Programs\metascience-web'
    & $npm install --global --prefix $pre --cache (Join-Path $env:TEMP 'metascience-npm-cache') is-number@7.0.0 2>&1 | Out-Null
    Check 'npm installs into a folder under the profile' ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath "$pre\node_modules\is-number\package.json")) "exit $LASTEXITCODE"
  } else { Check 'npm found' $false 'no npm on PATH' }

  # ---- uv / Python: a project folder and uv's own cache and Python under the profile
  $pp = Join-Path $prof 'py'; New-Item -ItemType Directory -Force -Path $pp | Out-Null
  & uv venv --quiet --python 3.12 (Join-Path $pp '.venv') 2>&1 | Out-Null
  $pyo = ((& (Join-Path $pp '.venv\Scripts\python.exe') -c "import pathlib,sys; print(pathlib.Path(sys.prefix).exists())") 2>&1 | Out-String).Trim()
  Check 'uv makes a working Python environment under the profile' ($pyo -eq 'True') $pyo

  # ---- OpenCode: a settings file pointing at a key file under the profile ({file:...}, written as the setup does)
  $oc = (Get-Command opencode -ErrorAction SilentlyContinue).Source
  if ($oc) {
    $kd = Join-Path $prof '.config\metascience\keys'; New-Item -ItemType Directory -Force -Path $kd | Out-Null
    [IO.File]::WriteAllText((Join-Path $kd 'openrouter.key'), 'sk-or-v1-test')
    $proj = Join-Path $prof 'MetaScience'; New-Item -ItemType Directory -Force -Path $proj | Out-Null
    $w = @"
import sys, pathlib; sys.path.insert(0, r'$Root\lib')
import course_setup as c
key = (pathlib.Path(r'$kd') / 'openrouter.key').as_posix()
doc = {'`$schema': 'https://opencode.ai/config.json', 'provider': {'openrouter': {'options': {'apiKey': '{file:' + key + '}'}}}}
(pathlib.Path(r'$proj') / 'opencode.json').write_text(c.opencode_json(doc), encoding='utf-8')
"@
    $wf = Join-Path $top 'oc.py'; [IO.File]::WriteAllText($wf, $w)
    $wo = (& uv run --no-project --python 3.12 --quiet python $wf 2>&1) | Out-String
    Check 'the setup writes OpenCode settings under the profile' ($LASTEXITCODE -eq 0) $wo.Trim()
    Push-Location -LiteralPath $proj
    # OpenCode 2: --standalone, else the call joins a background service on a fixed port that another run may have
    # started with its own settings (2026-12-10: a test's leftover service held the port and this check failed);
    # OpenCode 1.x refuses the flag
    $ocMajor = if ("$((& $oc --version) 2>$null)" -match '(\d+)\.\d+') { [int]$Matches[1] } else { 0 }
    $sa = @(if ($ocMajor -ge 2) { '--standalone' })
    try { $o = (& $oc debug config @sa) 2>&1 | Out-String; $code = $LASTEXITCODE } finally { Pop-Location }
    Check 'OpenCode reads a settings file with a key file under the profile' ($code -eq 0 -and $o -notmatch 'bad file reference') "exit $code $($o.Substring(0, [Math]::Min(1500, $o.Length)))"
  } else { Check 'OpenCode found' $false 'no opencode on PATH' }
  }
} catch {
  # a step that stops the test skips every check after it: that is a failure, never a pass (d-1c5377: a missing
  # StateDir ended the Quarto part early and the test still said 6 passed, 0 failed)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  foreach ($v in $keep.Keys) { [Environment]::SetEnvironmentVariable($v, $keep[$v], 'Process') }
  Remove-Item -Recurse -Force -LiteralPath $top -ErrorAction SilentlyContinue
}
"non-ASCII profile: $pass passed, $fail failed"
exit $fail
