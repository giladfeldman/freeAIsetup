# Node.js without admin rights (d-1c0491): winget has no per-account Node.js installer, and its all-users one asks for
# admin rights; a student who clicked No got no Node.js, and the website tools and Codex then failed with a line about
# "never upgrading software". Tests the functions of setup-windows.ps1 on scratch folders, with a small stand-in Node.js
# zip and checksum list; nothing real is downloaded or installed. Run: powershell -ExecutionPolicy Bypass -File tests\node-direct.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path $env:TEMP ("ms-node-{0}" -f [guid]::NewGuid())
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }

$tokens = $null; $errs = $null
$setup = Join-Path $root 'setup-windows.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($setup, [ref]$tokens, [ref]$errs)
$want = 'Install-NodeDirect', 'Install-NpmTools', 'Is-Tool', 'Not-Tool', 'Winget-Install', 'Arp-Names', 'Arp-Grew', 'Log', 'Say', 'Warn', 'Fail', 'Ok', 'Row', 'Signed-By', 'Not-Signed'
$def = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in $want }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
$def += "`n`$script:Rows = New-Object System.Collections.ArrayList"
$def += "`n" + (@($ast.FindAll({ param($a) $a -is [Management.Automation.Language.AssignmentStatementAst] -and $a.Left.Extent.Text -eq '$Signers' }, $true))[0].Extent.Text)
$saveLa = $env:LOCALAPPDATA; $saveTemp = $env:TEMP
try {
  # a stand-in Node.js zip (node-v22.99.0-win-x64\node.exe) and its checksum list
  $name = 'node-v22.99.0-win-x64'
  $src = Join-Path $work "zipsrc\$name"
  New-Item -ItemType Directory -Force -Path $src | Out-Null
  Set-Content -LiteralPath (Join-Path $src 'node.exe') -Value 'x'; Set-Content -LiteralPath (Join-Path $src 'npm.cmd') -Value 'x'
  $fakeZip = Join-Path $work "$name.zip"
  Compress-Archive -Path $src -DestinationPath $fakeZip
  $sha = (Get-FileHash -LiteralPath $fakeZip -Algorithm SHA256).Hash.ToLowerInvariant()
  $goodSums = Join-Path $work 'sums-good.txt'; $badSums = Join-Path $work 'sums-bad.txt'
  Set-Content -LiteralPath $goodSums -Value @("$('0' * 64)  node-v22.99.0-win-arm64.zip", "$sha  $name.zip", "$('1' * 64)  $name.7z")
  Set-Content -LiteralPath $badSums -Value @("$('2' * 64)  $name.zip")
  $la = Join-Path $work 'la'; $tmp = Join-Path $work 'tmp'
  New-Item -ItemType Directory -Force -Path $la, $tmp | Out-Null
  $env:LOCALAPPDATA = $la; $env:TEMP = $tmp
  $dest = Join-Path $la 'Programs\nodejs'
  function Stubs($sums) {
    return @"
`$script:Blocked = @(); `$DryRun = `$false; `$LogFile = '$work\t.log'; `$env:PROCESSOR_ARCHITECTURE = 'AMD64'
function Download(`$u, `$d) { Add-Content -LiteralPath '$work\urls.txt' -Value `$u; if (`$u -like '*SHASUMS256.txt') { Copy-Item -LiteralPath '$sums' -Destination `$d; return `$true }; if (`$u -like '*$name.zip') { Copy-Item -LiteralPath '$fakeZip' -Destination `$d; return `$true }; return `$false }
"@
  }
  $signedOk = "function Signed-By(`$f, `$n) { Add-Content -LiteralPath '$work\signed.txt' -Value `"`$n `$f`"; `$true }`n"

  # 1. the zip matches its checksum and is signed: unpacked into this account's Programs\nodejs, temp files removed
  $r = & ([scriptblock]::Create("$def`n$(Stubs $goodSums)`n$signedOk Install-NodeDirect"))
  Check 'Node.js zip: unpacked into this account''s Programs\nodejs' ($r -eq $dest -and (Test-Path (Join-Path $dest 'node.exe')) -and (Test-Path (Join-Path $dest 'npm.cmd'))) "got $r"
  $urls = @(Get-Content -LiteralPath "$work\urls.txt")
  Check 'Node.js zip: from nodejs.org, checksum list first' ($urls[0] -eq 'https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt' -and $urls[1] -eq "https://nodejs.org/dist/latest-v22.x/$name.zip") ($urls -join ', ')
  Check 'Node.js zip: node.exe had its signature checked as Node.js' ((Get-Content -LiteralPath "$work\signed.txt" -ErrorAction SilentlyContinue) -match '^Node\.js .*node\.exe$')
  Check 'Node.js zip: no temp files left' (@(Get-ChildItem -LiteralPath $tmp -Force).Count -eq 0) ((Get-ChildItem -LiteralPath $tmp -Force | ForEach-Object Name) -join ', ')

  # 2. a folder that is already there is never touched
  Set-Content -LiteralPath (Join-Path $dest 'mine.txt') -Value 'student file'
  $r = & ([scriptblock]::Create("$def`n$(Stubs $goodSums)`n$signedOk Install-NodeDirect"))
  Check 'Node.js zip: an existing Programs\nodejs is left alone' (-not $r -and (Get-Content -LiteralPath (Join-Path $dest 'mine.txt')) -eq 'student file') "got $r"
  Remove-Item -LiteralPath $dest -Recurse -Force

  # 3. the download does not match the published checksum: refused, nothing unpacked
  $r = & ([scriptblock]::Create("$def`n$(Stubs $badSums)`n$signedOk Install-NodeDirect")) 6>$null
  Check 'Node.js zip: a checksum mismatch is refused' (-not $r -and -not (Test-Path $dest) -and @(Get-ChildItem -LiteralPath $tmp -Force).Count -eq 0) "got $r"

  # 4. node.exe not signed by the OpenJS Foundation (the stand-in carries no signature; the real check runs)
  $r = & ([scriptblock]::Create("$def`n$(Stubs $goodSums)`n Install-NodeDirect")) 6>$null
  $log = Get-Content -LiteralPath "$work\t.log" -Raw -ErrorAction SilentlyContinue
  Check 'Node.js zip: an unsigned node.exe is refused' (-not $r -and -not (Test-Path $dest) -and $log -match 'WARN Node\.js the download is not signed by OpenJS Foundation') "got $r"

  # 5. winget for Node.js: only the per-account try, never the all-users installer that asks for admin rights
  $rn = "function Run-Native(`$e, `$a, `$t) { Add-Content -LiteralPath '$work\winget.txt' -Value (`$a -join ' '); return -1978335216 }`nfunction Refresh-Path {}`n"
  $r = & ([scriptblock]::Create("$def`n$(Stubs $goodSums)`n$rn Winget-Install 'OpenJS.NodeJS.LTS'"))
  $calls = @(Get-Content -LiteralPath "$work\winget.txt")
  Check 'winget Node.js: per-account only, no admin prompt' (-not $r -and $calls.Count -eq 1 -and $calls[0] -match '--scope user') ($calls -join ' | ')

  # 6. a cancelled admin prompt (winget 0x8A15010C, installer exit 1602) is remembered, so the message can say so
  Remove-Item -LiteralPath "$work\winget.txt" -Force
  $rn2 = "function Run-Native(`$e, `$a, `$t) { return -1978334964 }`nfunction Refresh-Path {}`n"
  $r = & ([scriptblock]::Create("$def`n$(Stubs $goodSums)`n$rn2 `$null = Winget-Install 'Git.Git'; `$script:WingetCancelled"))
  Check 'winget: a cancelled admin prompt is recorded' ($r -eq $true) "got $r"

  # 7. a website tool when Node.js is missing: no "never upgrades" line (nothing was here to upgrade)
  $nt = "function Have(`$c) { `$false }`nfunction Node-Version { `$null }`nfunction Npm-Install { `$false }`n"
  $out = & ([scriptblock]::Create("$def`n$(Stubs $goodSums)`n$nt Install-NpmTools 'web' @(@{ pkg = 'vercel'; cmd = 'vercel'; name = 'Vercel CLI' }) '20.19.0'")) 6>&1 | Out-String
  $log = Get-Content -LiteralPath "$work\t.log" -Raw
  $line = ($log -split "`n" | Where-Object { $_ -match 'FAIL\s+Vercel CLI' } | Select-Object -Last 1)
  Check 'Node.js missing: the tool line points to the Node.js line, not to the upgrade rule' ($line -and $line -notmatch 'never upgrades' -and $line -match 'Node\.js line') $line
  $nt2 = "function Have(`$c) { `$false }`nfunction Node-Version { [version]'18.0.0' }`n"
  $null = & ([scriptblock]::Create("$def`n$(Stubs $goodSums)`n$nt2 Install-NpmTools 'web' @(@{ pkg = 'vercel'; cmd = 'vercel'; name = 'Vercel CLI' }) '20.19.0'")) 6>&1 | Out-String
  $log = Get-Content -LiteralPath "$work\t.log" -Raw
  $line = ($log -split "`n" | Where-Object { $_ -match 'FAIL\s+Vercel CLI' } | Select-Object -Last 1)
  Check 'Node.js too old: the upgrade rule is named' ($line -match 'Node\.js 18\.0\.0 is too old' -and $line -match 'never upgrades') $line

  # 8. the main install loop uses the second route for Node.js and records it for the uninstall
  $txt = Get-Content -LiteralPath $setup -Raw
  Check 'install loop: Node.js falls back to Install-NodeDirect and records the folder' ($txt -match "\`$t\.name -eq 'Node\.js' -and \(\`$ndir = Install-NodeDirect\)\)\s*\{\s*Record-Install 'node' 'dir' \`$ndir")
  # the Mac twin of message 7
  $mac = Get-Content -LiteralPath (Join-Path $root 'setup-mac.sh') -Raw
  Check 'Mac: "Node.js is missing" no longer names the upgrade rule' ($mac -notmatch 'Node\.js is missing"\); it needs Node\.js \$min or newer \(this setup never upgrades')
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  $env:LOCALAPPDATA = $saveLa; $env:TEMP = $saveTemp
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"RESULT pass=$pass fail=$fail"
exit $fail
