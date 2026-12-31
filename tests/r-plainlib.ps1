# R's package folder on a Windows account whose name has non-English letters (d-b27948): pandoc cannot read such a
# folder name, so R Markdown fails ("recoverEncode: cannot encode character"). lib/fix_rlib.R puts a plain-letter
# folder first through ~/.Renviron; the uninstall takes the line out once no package is left there. Also: setup and
# uninstall use the FIRST folder when R_LIBS_USER names several (Windows ';', Mac ':').
# No second account: LOCALAPPDATA (R's default package folder) and R_USER (R's "~") point into a test folder.
# Needs R 4.x with rmarkdown installed in this account's R library (copied, about 25 packages, for the report case).
#   powershell -ExecutionPolicy Bypass -File tests\r-plainlib.ps1 [-Root <folder holding setup-windows.ps1 and lib>]
# Exit code = number of failures.
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Continue'
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name  $detail"; $script:fail++ } }
function Lift($file, [string[]]$names) {
  $ast = [Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$null)
  (@($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in $names }, $true)) |
    ForEach-Object { $_.Extent.Text }) -join "`n"
}
$rbin = @(Get-ChildItem -Directory -Path "$env:LOCALAPPDATA\Programs\R\R-*", "$env:ProgramFiles\R\R-*" -ErrorAction SilentlyContinue |
  Sort-Object { [version]($_.Name -replace '^R-', '') } | Select-Object -Last 1 | ForEach-Object { Join-Path $_.FullName 'bin' })[0]
$rs = Join-Path "$rbin" 'Rscript.exe'
if (-not $rbin -or -not (Test-Path -LiteralPath $rs)) { "FAIL no R found"; exit 1 }
$srcLib = ((& $rs -e "cat(.libPaths()[1])") 2>$null | Out-String).Trim()
$fix = Join-Path $Root 'lib\fix_rlib.R'

$work = Join-Path ([IO.Path]::GetTempPath()) ("ms-rplain-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$name = 'Jos' + [char]0xE9 + [char]0x6D4B + [char]0x8BD5
$lad = Join-Path $work "$name\AppData\Local"; $rhome = Join-Path $work 'home'; $plainRoot = Join-Path $work 'pd\metascience-test'
New-Item -ItemType Directory -Force -Path $lad, $rhome, $plainRoot | Out-Null
$renv = Join-Path $rhome '.Renviron'
$keep = @{}; foreach ($v in 'LOCALAPPDATA', 'R_USER', 'R_LIBS_USER', 'R_ENVIRON_USER', 'HOME', 'MS_WANT', 'MS_WANT1') { $keep[$v] = [Environment]::GetEnvironmentVariable($v) }
function R-Out([string]$expr) { ((& $rs -e $expr) 2>&1 | Out-String).Trim() }
try {
  $env:LOCALAPPDATA = $lad; $env:R_USER = $rhome; $env:HOME = $rhome
  Remove-Item Env:\R_LIBS_USER, Env:\R_ENVIRON_USER -ErrorAction SilentlyContinue
  $ver = R-Out "cat(paste(R.version[['major']], strsplit(R.version[['minor']], '.', fixed=TRUE)[[1]][1], sep='.'))"
  # Paths go into R through environment variables and R answers TRUE/FALSE: R's printed output is decoded with the
  # console's code page, which turns the non-English letters into other letters when no console is attached (a queue run).
  $defLib = Join-Path $lad "R\win-library\$ver"   # R's own default on Windows
  $env:MS_WANT = $defLib
  Check 'set-up: R''s own package folder is the one under the non-English name' ((R-Out "cat(normalizePath(Sys.getenv('R_LIBS_USER'), '/', FALSE) == normalizePath(Sys.getenv('MS_WANT'), '/', FALSE))") -eq 'TRUE') $defLib
  New-Item -ItemType Directory -Force -Path $defLib | Out-Null   # R lists a package folder only once it exists

  # 1. fix_rlib.R: the line, and R's folders after it
  $o1 = ((& $rs $fix ($plainRoot -replace '\\', '/')) 2>&1 | Out-String)
  $lp = R-Out "cat(.libPaths(), sep='|')"
  $want1 = ($plainRoot -replace '\\', '/') + "/R/win-library/$ver"
  Check 'fix_rlib: says FIXED and writes its line' ($o1 -match '^FIXED' -and (Test-Path -LiteralPath $renv) -and ((Get-Content -Raw -LiteralPath $renv) -match 'R_LIBS_USER="[^"]*/R/win-library/%v;')) $o1
  $env:MS_WANT1 = $want1
  $order = R-Out "lp <- .libPaths(); cat(length(lp) >= 2 && lp[1] == Sys.getenv('MS_WANT1') && normalizePath(lp[2], '/') == normalizePath(Sys.getenv('MS_WANT'), '/'))"
  Check 'R now puts the plain-letter folder first and keeps the old one second' ($order -eq 'TRUE') "$order; $lp"
  $o2 = ((& $rs $fix ($plainRoot -replace '\\', '/')) 2>&1 | Out-String)
  Check 'fix_rlib: a second run changes nothing' ($o2 -match '^OK already' -and @(Select-String -LiteralPath $renv -Pattern '^R_LIBS_USER=').Count -eq 1) $o2

  # 2. a real report: rmarkdown in the plain-letter folder works; the control (no line, packages under the name) fails
  $deps = @((R-Out "ip <- installed.packages(lib.loc='$($srcLib -replace '\\','/')'); d <- unique(c('rmarkdown', unlist(tools::package_dependencies('rmarkdown', db=ip, recursive=TRUE)))); cat(d[d %in% rownames(ip)], sep=' ')") -split ' ' | Where-Object { $_ })
  if ($deps -contains 'rmarkdown') {
    $doc = Join-Path $work 'doc'; New-Item -ItemType Directory -Force -Path $doc | Out-Null
    Set-Content -LiteralPath (Join-Path $doc 't.Rmd') -Value "---`ntitle: t`noutput: html_document`n---`n`n``````{r}`n1+1`n```````n" -Encoding UTF8
    $made = @{}
    foreach ($case in 'fixed', 'control') {
      if ($case -eq 'control') { Move-Item -LiteralPath $renv -Destination "$renv.off" }
      $to = if ($case -eq 'fixed') { $want1 } else { $defLib }   # test folders only, never R's own library
      New-Item -ItemType Directory -Force -Path $to | Out-Null
      foreach ($p in $deps) { Copy-Item -Recurse -Force -LiteralPath (Join-Path $srcLib $p) -Destination $to }
      Push-Location $doc
      Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $doc 't.html')
      $null = & $rs -e "rmarkdown::render('t.Rmd', quiet=TRUE)" 2>&1
      $made[$case] = Test-Path (Join-Path $doc 't.html'); Pop-Location
    }
    Move-Item -LiteralPath "$renv.off" -Destination $renv
    Check 'control: rmarkdown under the non-English name makes no report' (-not $made.control)
    Check 'R Markdown makes the report with the plain-letter folder' $made.fixed
  } else { "SKIP report case (no rmarkdown in $srcLib)" }

  # 3. left alone: the student's own R_LIBS_USER line; R_LIBS_USER set outside R; a plain-letter folder
  $own = "R_LIBS_USER=D:/$name/myR"   # the student's own folder, also under non-English letters
  [IO.File]::WriteAllText($renv, $own + "`n", (New-Object Text.UTF8Encoding $false))
  $o3 = ((& $rs $fix ($plainRoot -replace '\\', '/')) 2>&1 | Out-String)
  Check 'fix_rlib: the student''s own R_LIBS_USER line stays, nothing added' ($o3 -match '^SKIP' -and ([IO.File]::ReadAllText($renv)).Trim() -eq $own) $o3
  Remove-Item -LiteralPath $renv
  $o4 = ((& $rs $fix ($plainRoot -replace '\\', '/') 'own') 2>&1 | Out-String)
  Check 'fix_rlib: R_LIBS_USER set outside R is left alone' ($o4 -match '^SKIP' -and -not (Test-Path -LiteralPath $renv)) $o4
  $env:LOCALAPPDATA = Join-Path $work 'plainlad'
  $o5 = ((& $rs $fix ($plainRoot -replace '\\', '/')) 2>&1 | Out-String)
  Check 'fix_rlib: a plain-letter package folder changes nothing' ($o5 -match '^OK plain' -and -not (Test-Path -LiteralPath $renv)) $o5
  $env:LOCALAPPDATA = $lad

  # 4. the setup's Use-PlainRLib (stand-in plain folder): runs fix_rlib.R, records the change for the uninstall
  $state = Join-Path $work 'state'; New-Item -ItemType Directory -Force -Path $state | Out-Null
  $defs = Lift (Join-Path $Root 'setup-windows.ps1') 'Use-PlainRLib', 'R-Verdict', 'Record-Install', 'Log'
  $stub = "function Has-Part(`$p) { `$p -eq 'r' }; function Have(`$c) { `$true }; function Own-PlainHome(`$p) { '$plainRoot' }
function Ok(`$a, `$b) { `$global:said += `"OK `$a`" }; function Warn(`$a, `$b) { `$global:said += `"WARN `$a `$b`" }; function Rscript { & '$rs' @args }"
  $global:said = @()
  if ($defs -match 'function Use-PlainRLib') {
    & ([scriptblock]::Create("$defs`n$stub`n`$ScriptDir = '$Root'; `$StateDir = '$state'; `$LogFile = '$work\setup.log'; `$DryRun = `$false; Use-PlainRLib"))
  }
  $tsv = @(Get-Content -LiteralPath (Join-Path $state 'installed.tsv') -Encoding UTF8 -ErrorAction SilentlyContinue)
  Check 'setup: Use-PlainRLib moves the package folder and records it' ($global:said -contains 'OK R package folder' -and $tsv -contains "r`trenviron`tR_LIBS_USER" -and (Test-Path -LiteralPath $renv)) "said: $($global:said -join ' | '); tsv: $($tsv -join ' | ')"

  # 5. two folders in R_LIBS_USER: the setup lists (and installs into) the first one only
  $a = Join-Path $work 'liba'; $b = Join-Path $work 'libb'; New-Item -ItemType Directory -Force -Path $a, $b | Out-Null
  Copy-Item -Recurse -LiteralPath (Join-Path $srcLib 'R6') -Destination $a -ErrorAction SilentlyContinue
  $sw = Get-Content -Raw -LiteralPath (Join-Path $Root 'setup-windows.ps1')
  $listLib = if ($sw -match '\$listLib = "([^"]+)"') { $Matches[1] } else { '' }
  $env:R_LIBS_USER = "$($a -replace '\\','/');$($b -replace '\\','/')"
  $got = R-Out $listLib
  Remove-Item Env:\R_LIBS_USER
  Check 'setup: with two folders in R_LIBS_USER it lists the packages of the first' ($got -match '\bR6\b') "$got"
  Check "setup: installs into the first folder, never into the whole 'a;b' text" ($sw -notmatch "lib <- Sys.getenv\('R_LIBS_USER'\);" -and $sw -match "lib <- strsplit\(Sys.getenv\('R_LIBS_USER'\), ';', fixed=TRUE\)\[\[1\]\]\[1\]")
  foreach ($f in 'lib\uninstall-windows.ps1', 'lib\uninstall-mac.sh', 'setup-mac.sh') {
    $t = Get-Content -Raw -LiteralPath (Join-Path $Root $f)
    Check "${f}: uses the first R_LIBS_USER folder" ($t -notmatch "lib=Sys.getenv\('R_LIBS_USER'\)" -and $t -notmatch 'cat\(Sys.getenv\("R_LIBS_USER"\)\)' -and $t -match 'strsplit\(Sys.getenv\(.R_LIBS_USER.\)')
  }

  # 6. the uninstall: the line stays while a package is still in the folder; goes, with the folder, once none is left
  $un = Lift (Join-Path $Root 'lib\uninstall-windows.ps1') 'Remove-RlibLine', 'Refusal', 'Remove-Folder', 'Is-Link', 'Log', 'Remove-Later'
  $ustub = "`$WaitPid = 0; `$PackDir = 'x:\none'; `$StateDir = 'x:\none'; `$LogFile = '$work\un.log'; `$DryRun = `$false; `$script:Later = @(); function Ok(`$a, `$b) {}; function Say(`$m) {}"
  $rlibRoot = Join-Path $plainRoot 'R'
  New-Item -ItemType Directory -Force -Path (Join-Path $rlibRoot "win-library\$ver\mypkg") | Out-Null
  Set-Content -LiteralPath (Join-Path $rlibRoot "win-library\$ver\mypkg\DESCRIPTION") -Value 'Package: mypkg'
  Get-ChildItem -LiteralPath (Join-Path $rlibRoot "win-library\$ver") -Directory | Where-Object Name -ne 'mypkg' | Remove-Item -Recurse -Force
  $call = "$un`n$ustub`nRemove-RlibLine '$renv'"
  if ($un -match 'function Remove-RlibLine') { & ([scriptblock]::Create($call)) }
  Check 'uninstall: a package the student added there keeps the line and the folder' ((Get-Content -Raw -LiteralPath $renv) -match 'R_LIBS_USER=' -and (Test-Path -LiteralPath $rlibRoot))
  Remove-Item -Recurse -Force -LiteralPath (Join-Path $rlibRoot "win-library\$ver\mypkg")
  if ($un -match 'function Remove-RlibLine') { & ([scriptblock]::Create($call)) }
  $after = if (Test-Path -LiteralPath $renv) { Get-Content -Raw -LiteralPath $renv } else { '' }
  Check 'uninstall: with no package left, the line and the folder go (a copy of the file is kept)' ($after -notmatch 'R_LIBS_USER=' -and $after -notmatch 'MetaScience setup: R packages' -and -not (Test-Path -LiteralPath $rlibRoot) -and (Test-Path -LiteralPath "$renv.metascience-backup")) $after
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  foreach ($v in $keep.Keys) { [Environment]::SetEnvironmentVariable($v, $keep[$v], 'Process') }
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"$pass passed, $fail failed"
exit $fail
