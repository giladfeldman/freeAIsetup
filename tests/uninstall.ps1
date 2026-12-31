# The uninstall removes what the setup recorded installing and nothing else, keeps the course folder unless the
# student types DELETE, and keeps its record and the chosen parts true afterwards. Runs on this computer and removes
# nothing real: the record points at scratch folders, and other programs' uninstallers (winget, R, the update task)
# are only named in the log (MS_TEST_FAKE_UNINSTALL). Also checks the setup's own Record-Install.
#   powershell -ExecutionPolicy Bypass -File tests\uninstall.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$work = Join-Path $env:TEMP ("ms-uninstall-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$state = Join-Path $work 'state'
$env:MS_STATE_DIR = $state; $env:MS_TEST_FAKE_UNINSTALL = '1'
$pass = 0; $fail = 0
function Check($name, [bool]$ok, $detail = '') { if ($ok) { "PASS $name"; $script:pass++ } else { "FAIL $name $detail"; $script:fail++ } }
function D($n) { Join-Path $work $n }
function Make-State([switch]$NoRecord) {
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  foreach ($d in 'rstudio', 'quarto\bin', 'mingit', 'opencode-cli', 'R-4.6.2', 'course', 'was-here-before', 'state\pack\lib') { New-Item -ItemType Directory -Force -Path (D $d) | Out-Null }
  foreach ($f in 'rstudio.lnk', 'uv.exe', 'R-4.6.2\unins000.exe', 'was-here-before\keep.txt', 'course\my-notes.txt') { Set-Content -LiteralPath (D $f) -Value 'x' }
  Set-Content -LiteralPath (Join-Path $state 'parts.txt') -Value 'r rstudio quarto python node' -Encoding ASCII
  if (-not $NoRecord) {
    $rec = @("rstudio`tdir`t$(D 'rstudio')", "rstudio`tfile`t$(D 'rstudio.lnk')", "quarto`tdir`t$(D 'quarto')",
             "r`twinget`tRProject.R", "r`tinno`t$(D 'R-4.6.2')", "r`trpkg`tstatcheck", "r`trpkg`tmetafor", "node`twinget`tOpenJS.NodeJS.LTS",
             "core`tdir`t$(D 'mingit')", "core`tdir`t$(D 'opencode-cli')", "core`tfile`t$(D 'uv.exe')", "core`tapp`tNoSuchAppForThisTest*",
             "core`tpack`t$(Join-Path $state 'pack')", "core`ttask`tMetaScience pack update", "core`tpath`t$(D 'quarto')\bin",
             "course`tdir`t$(D 'course')")
    Set-Content -LiteralPath (Join-Path $state 'installed.tsv') -Value $rec -Encoding UTF8
  }
}
function Run-Un([string[]]$a, $answers = @()) {
  $in = D 'in.txt'; Set-Content -LiteralPath $in -Value $answers -Encoding ASCII
  $p = Start-Process -FilePath 'powershell.exe' -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $root 'lib\uninstall-windows.ps1')`"") + $a) `
       -RedirectStandardInput $in -RedirectStandardOutput (D 'out.txt') -RedirectStandardError (D 'err.txt') -PassThru -WindowStyle Hidden
  $null = $p.Handle; $p.WaitForExit(); return $p.ExitCode
}
function Out { Get-Content -LiteralPath (D 'out.txt') -Raw }
function Rec { if (Test-Path -LiteralPath (Join-Path $state 'installed.tsv')) { @(Get-Content -LiteralPath (Join-Path $state 'installed.tsv')) } else { @() } }
function LogOf { $l = [regex]::Match((Out), 'log: (\S+\.log)').Groups[1].Value; if ($l -and (Test-Path -LiteralPath $l)) { Get-Content -LiteralPath $l -Raw } else { '' } }

try {
  # 1. one part, no questions: only that part goes; the record and the chosen parts follow
  Make-State
  $code = Run-Un @('-Parts', 'rstudio', '-Yes')
  Check 'rstudio only: exit 0' ($code -eq 0) "exit $code $(Out)"
  Check 'rstudio only: its folder and shortcut removed' (-not (Test-Path (D 'rstudio')) -and -not (Test-Path (D 'rstudio.lnk')))
  Check 'rstudio only: other parts untouched' ((Test-Path (D 'quarto')) -and (Test-Path (D 'mingit')) -and (Test-Path (Join-Path $state 'pack')))
  Check 'rstudio only: record no longer lists it' (-not ((Rec) -match '^rstudio')) ((Rec) -join ' | ')
  Check 'rstudio only: record still lists the rest, without the old update task' (@(Rec | Where-Object { $_ -match '^(quarto|r|node|core|course)\t' }).Count -eq 13 -and -not ((Rec) -match '^core\ttask\t')) "$(@(Rec).Count) lines"
  Check 'rstudio only: the old daily update task is removed too' ((LogOf) -match 'would run: schtasks\.exe /delete /tn "MetaScience pack update" /f')
  Check 'rstudio only: not reinstalled by the next update (parts.txt)' ((Get-Content (Join-Path $state 'parts.txt') -Raw).Trim() -eq 'r quarto python node')

  # 1b. a list saved as "all" (by hand; the setup saves each part): removing R takes R and RStudio out of it
  Make-State; Set-Content -LiteralPath (Join-Path $state 'parts.txt') -Value 'all' -Encoding ASCII
  $null = Run-Un @('-Parts', 'r', '-Yes')
  Check 'saved all, R removed: each other part kept, R and RStudio gone' ((Get-Content (Join-Path $state 'parts.txt') -Raw).Trim() -eq 'quarto python node vscode web codex claude') (Get-Content (Join-Path $state 'parts.txt') -Raw)

  # 1c. Mistral Vibe (added 2026-12-23): signed out before its folders go; a sign-in from before the setup is left alone;
  #     it goes with the AI part (it runs on uv's Python); a sign-out that fails is said and stops nothing
  function Vibe-State([switch]$NoOld) {
    Make-State; New-Item -ItemType Directory -Force -Path (D 'vt\mistral-vibe'), (D 'vb'), (D 'vh\.vibe') | Out-Null; Set-Content -LiteralPath (D 'vb\vibe.exe') -Value 'x'
    $r = @("vibe`tdir`t$(D 'vt\mistral-vibe')", "vibe`tfile`t$(D 'vb\vibe.exe')"); if (-not $NoOld) { $r += "vibe`tdir`t$(D 'vh\.vibe')" }
    Add-Content -LiteralPath (Join-Path $state 'installed.tsv') -Value $r -Encoding UTF8
  }
  Vibe-State; $code = Run-Un @('-Parts', 'vibe', '-Yes'); $log = LogOf
  Check 'vibe: signed out, then its folder, command and sign-in go' ($code -eq 0 -and $log -match 'would run: .*vb\\vibe\.exe logout' -and (Out) -match 'signed out' -and -not ((Test-Path (D 'vt\mistral-vibe')) -or (Test-Path (D 'vb\vibe.exe')) -or (Test-Path (D 'vh\.vibe')))) "exit $code $(Out)"
  Check 'vibe: the other parts stay, the record no longer lists it' ((Test-Path (D 'quarto')) -and (Test-Path (D 'uv.exe')) -and -not ((Rec) -match '^vibe'))
  Vibe-State -NoOld; $code = Run-Un @('-Parts', 'vibe', '-Yes')
  Check 'vibe, a sign-in from before the setup: not signed out, its folder kept' ($code -eq 0 -and (LogOf) -notmatch 'logout' -and (Test-Path (D 'vh\.vibe')) -and -not (Test-Path (D 'vb\vibe.exe'))) "exit $code $(Out)"
  $env:MS_TEST_FAKE_EXIT = 'logout=1'; Vibe-State; $code = Run-Un @('-Parts', 'vibe', '-Yes'); Remove-Item Env:\MS_TEST_FAKE_EXIT
  Check 'vibe, the sign-out fails: said, with where to delete it, and the rest is removed' ($code -eq 0 -and (Out) -match 'could not sign out by itself' -and -not (Test-Path (D 'vb\vibe.exe'))) "exit $code $(Out)"
  Vibe-State; $code = Run-Un @('-Parts', 'ai', '-Yes')
  Check 'the AI part removed: Mistral Vibe goes too, and it is said' ($code -eq 0 -and (Out) -match 'Mistral Vibe is removed too' -and -not (Test-Path (D 'vt\mistral-vibe'))) "exit $code $(Out)"
  Vibe-State; $code = Run-Un @('-Parts', 'quarto', '-Yes')
  Check 'another part removed: Mistral Vibe stays' ($code -eq 0 -and (Test-Path (D 'vb\vibe.exe')) -and (Out) -notmatch 'Mistral Vibe') "exit $code $(Out)"

  # 1d. what Install-Vibe records (2026-12-23, first real run: a one-element list of lists was flattened, so its main
  #     folder was not recorded and 260 MB stayed after the uninstall). uv is a stand-in that makes the same files.
  #     Never the sign-in folder of an install that failed, and never a finished install of the student's own (2026-12-23).
  function Vibe-Records([string[]]$Before, [switch]$Receipt, [switch]$Broken) {
    Make-State; $vtools = D 'uvt'; $vbin = D 'uvb'; $vhome = D 'uvh'; New-Item -ItemType Directory -Force -Path $vtools, $vbin, (Join-Path $vhome 'AppData\Local') | Out-Null   # without AppData\Local PowerShell writes its cache into the current folder
    foreach ($b in $Before) { New-Item -ItemType Directory -Force -Path (D $b) | Out-Null }
    if ($Receipt) { Set-Content -LiteralPath (D 'uvt\mistral-vibe\uv-receipt.toml') -Value 'x' }
    $StateDir = $env:MS_STATE_DIR
    $tk = $null; $er = $null; $a = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'setup-windows.ps1'), [ref]$tk, [ref]$er)
    $src = @($a.FindAll({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Install-Vibe' }, $true))[0].Extent.Text
    $oldHome = $env:USERPROFILE
    try { $env:USERPROFILE = $vhome
      & { $DryRun = $false; $VibePkg = 'x'; $VibeCutoff = 'x'; $LogFile = D 'v.log'; $standIn = @{ on = $false }; $rec = New-Object System.Collections.ArrayList
          function Have($c) { $c -eq 'uv' }; function Is-Tool($c) { $standIn.on }; function Not-Tool { }; function Ok { }; function Fail { }; function Log { }; function Add-UserPath { }; function Warn($a, $b) { [void]$rec.Add("WARN $b") }
          function uv { if ($args -contains '--bin') { $vbin } else { $vtools } }
          function Run-Native { if ($Broken) { return 2 }; New-Item -ItemType Directory -Force -Path (Join-Path $vtools 'mistral-vibe') | Out-Null; foreach ($n in 'vibe', 'vibe-acp', 'vibe-app-server') { Set-Content -LiteralPath (Join-Path $vbin "$n.exe") -Value 'x' }; $standIn.on = $true; 0 }
          function Record-Install($part, $kind, $target) { [void]$rec.Add("$part $kind $(Split-Path -Leaf $target)") }
          . ([scriptblock]::Create($src)); Install-Vibe; ($rec | Sort-Object) -join ', ' }
    } finally { $env:USERPROFILE = $oldHome }
  }
  $o = Vibe-Records @()
  Check 'Install-Vibe records its folder, three commands and its settings' ($o -eq 'vibe dir .vibe, vibe dir mistral-vibe, vibe file vibe.exe, vibe file vibe-acp.exe, vibe file vibe-app-server.exe') $o
  $o = Vibe-Records @('uvh\.vibe')
  Check 'Install-Vibe never records a sign-in folder that was there before' ($o -eq 'vibe dir mistral-vibe, vibe file vibe.exe, vibe file vibe-acp.exe, vibe file vibe-app-server.exe') $o
  $o = Vibe-Records @() -Broken
  Check 'Install-Vibe, the install failed: nothing recorded, so a sign-in the student makes later is theirs' ($o -eq '') $o
  $o = Vibe-Records @('uvt\mistral-vibe') -Receipt
  Check 'Install-Vibe, the student has their own outside PATH: said, not replaced, nothing recorded' ($o -match '^WARN already installed with uv') $o
  $o = Vibe-Records @('uvt\mistral-vibe')
  Check 'Install-Vibe after a run that was cut off: the half-made folder is recorded too' ($o -match 'vibe dir mistral-vibe') $o

  # 1e. the same for the other optional tools: sign-in and settings recorded after the install, only when it worked
  function Extras-Records([string]$Works, [string[]]$Before = @(), [string[]]$Other = @()) {   # $Works = the commands whose install works; $Other = a command of that name that does not answer as the tool
    Make-State; $eh = D 'exh'; New-Item -ItemType Directory -Force -Path (Join-Path $eh 'AppData\Local'), (Join-Path $eh 'AppData\Roaming') | Out-Null
    foreach ($b in $Before) { New-Item -ItemType Directory -Force -Path (Join-Path $eh $b) | Out-Null }
    $tk = $null; $er = $null; $a = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'setup-windows.ps1'), [ref]$tk, [ref]$er)
    $src = @($a.FindAll({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -in 'Install-Extras', 'Missing-Of' }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
    $old = $env:USERPROFILE, $env:APPDATA, $env:LOCALAPPDATA
    try { $env:USERPROFILE = $eh; $env:APPDATA = Join-Path $eh 'AppData\Roaming'; $env:LOCALAPPDATA = Join-Path $eh 'AppData\Local'
      & { $there = New-Object System.Collections.ArrayList; $rec = New-Object System.Collections.ArrayList; $WebTools = @(@{ cmd = 'vercel' }, @{ cmd = 'neonctl' }, @{ cmd = 'railway' })
          function Step { }; function Skip { }; function Say { }; function Install-GhCli { }; function Install-Vibe { }; function Has-Part($p) { $true }; function Have($c) { $there -contains $c -or $Other -contains $c }; function Is-Tool($c) { $there -contains $c }
          function Install-NpmTools($part, $tools, $min) { foreach ($t in $tools) { if ($Works.Split(' ') -contains $t.cmd) { [void]$there.Add($t.cmd) } } }
          function Record-Install($part, $kind, $target) { [void]$rec.Add("$part $kind $($target.Substring($eh.Length + 1))") }
          . ([scriptblock]::Create($src)); Install-Extras; ($rec | Sort-Object) -join ', ' }
    } finally { $env:USERPROFILE = $old[0]; $env:APPDATA = $old[1]; $env:LOCALAPPDATA = $old[2] }
  }
  # the GitHub CLI: its zip unpacks, or does not
  function Gh-Records([bool]$Works) {
    Make-State; $eh = D 'ghh'; New-Item -ItemType Directory -Force -Path (Join-Path $eh 'AppData\Local'), (Join-Path $eh 'AppData\Roaming') | Out-Null
    $tk = $null; $er = $null; $a = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'setup-windows.ps1'), [ref]$tk, [ref]$er)
    $src = @($a.FindAll({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Install-GhCli' }, $true))[0].Extent.Text
    $old = $env:APPDATA, $env:LOCALAPPDATA
    try { $env:APPDATA = Join-Path $eh 'AppData\Roaming'; $env:LOCALAPPDATA = Join-Path $eh 'AppData\Local'
      & { $rec = New-Object System.Collections.ArrayList; $DryRun = $false; $GhVersion = 'test'; $GhSha256 = @{ amd64 = 'x'; arm64 = 'x' }; $LogFile = D 'g.log'
          function Is-Tool { $false }; function Have { $false }; function Ok { }; function Fail { }; function Log { }; function Add-UserPath { }; function Download { $true }
          function Get-FileHash { [pscustomobject]@{ Hash = 'X' } }
          function Expand-Archive($LiteralPath, $DestinationPath, [switch]$Force) { New-Item -ItemType Directory -Force -Path (Join-Path $DestinationPath 'bin') | Out-Null; if ($Works) { Set-Content -LiteralPath (Join-Path $DestinationPath 'bin\gh.exe') -Value 'x' } else { throw 'cut off' } }
          function Record-Install($part, $kind, $target) { [void]$rec.Add("$part $kind $($target.Substring($eh.Length + 1))") }
          . ([scriptblock]::Create($src)); Install-GhCli; ($rec | Sort-Object) -join ', ' }
    } finally { $env:APPDATA = $old[0]; $env:LOCALAPPDATA = $old[1] }
  }
  $o = Gh-Records $false; Check 'GitHub CLI, unpacking failed: the half-made folder recorded, its sign-in folder not' ($o -eq 'web dir AppData\Local\Programs\GitHubCLI') $o
  $o = Gh-Records $true; Check 'GitHub CLI installed: its folder and sign-in folder recorded' ($o -eq 'web dir AppData\Local\Programs\GitHubCLI, web dir AppData\Roaming\GitHub CLI') $o
  $all = @{ vercel = 'web dir AppData\Local\com.vercel.cli, web dir AppData\Roaming\com.vercel.cli'; neonctl = 'web dir .config\neon'; railway = 'web dir .railway'; codex = 'codex dir .codex'; claude = 'claude dir .claude, claude file .claude.json' }
  $o = Extras-Records ''; Check 'optional tools, every install failed: no sign-in folder recorded' ($o -eq '') $o
  foreach ($t in $all.Keys) { $o = Extras-Records $t; Check "optional tools, only $t installed: its sign-in recorded, no other" ($o -eq $all[$t]) $o }
  $o = Extras-Records 'claude' @() @('codex', 'railway'); Check 'optional tools: a command that does not answer as the tool: its sign-in folder is not recorded' ($o -eq $all['claude']) $o
  $o = Extras-Records 'codex claude' @('.codex', '.claude'); Check 'optional tools: a sign-in folder from before is never recorded' ($o -eq 'claude file .claude.json') $o

  # 2. everything, no questions: all recorded things go, the course folder and what was here before stay
  Make-State
  $code = Run-Un @('-Parts', 'all', '-Yes')
  $log = LogOf
  Check 'all: exit 0' ($code -eq 0) "exit $code $(Out)"
  Check 'all: every recorded folder and file removed' (-not (@('rstudio', 'rstudio.lnk', 'quarto', 'mingit', 'opencode-cli', 'uv.exe') | Where-Object { Test-Path (D $_) }))
  Check 'all: the pack removed' (-not (Test-Path (Join-Path $state 'pack')))
  Check 'all: winget asked to remove R and Node.js (by exact id)' ($log -match 'would run: winget uninstall --id RProject\.R --exact' -and $log -match 'would run: winget uninstall --id OpenJS\.NodeJS\.LTS --exact')
  Check 'all: R packages removed from the user library, before R' ($log -match "remove\.packages\(c\('statcheck','metafor'\)" -and $log.IndexOf('remove.packages') -lt $log.IndexOf('RProject.R'))
  Check 'all: an R the setup installed next to an older R: its own uninstaller ran, its folder is gone' ($log -match 'would run: .*R-4\.6\.2\\unins000\.exe /VERYSILENT' -and -not (Test-Path (D 'R-4.6.2')))
  Check 'all: daily update task removed' ($log -match 'would run: schtasks\.exe /delete /tn "MetaScience pack update" /f')
  Check 'all: something that was here before is untouched' (Test-Path (D 'was-here-before\keep.txt'))
  Check 'all: course folder kept (no -RemoveCourse)' (Test-Path (D 'course\my-notes.txt'))
  Check 'all: the state folder is gone (nothing of the setup left)' (-not (Test-Path $state))

  # 2d (d-eaab8c). The setup's OpenCode removed, the course folder kept: the pack's OpenCode add-on file in it goes too
  #     (only when unchanged, i.e. the same content as the pack's record); kept when the student changed it, and kept
  #     when OpenCode stays
  function Plant-Addon($content, $recordOpenCode) {
    Make-State
    $pd = D 'course\.opencode\plugins'; New-Item -ItemType Directory -Force -Path $pd, (D 'course\.metascience'), (D 'home\.opencode\bin') | Out-Null
    Set-Content -LiteralPath (Join-Path $pd 'free-ai-switch.js') -Value 'the pack add-on' -Encoding ASCII -NoNewline
    $h = (Get-FileHash -LiteralPath (Join-Path $pd 'free-ai-switch.js')).Hash
    if ($content) { Set-Content -LiteralPath (Join-Path $pd 'free-ai-switch.js') -Value $content -Encoding ASCII -NoNewline }
    Set-Content -LiteralPath (D 'course\.metascience\kit-hashes.json') -Value ('{ ".opencode\\plugins\\free-ai-switch.js": "' + $h + '" }') -Encoding UTF8
    if ($recordOpenCode) { Add-Content -LiteralPath (Join-Path $state 'installed.tsv') -Value "core`tdir`t$(D 'home\.opencode')" -Encoding UTF8 }
  }
  Plant-Addon '' $true
  $null = Run-Un @('-Parts', 'all', '-Yes')
  Check 'add-on: the setup''s OpenCode removed -> the unchanged add-on file goes, the course folder stays' (-not (Test-Path (D 'course\.opencode')) -and (Test-Path (D 'course\my-notes.txt'))) (Out)
  Plant-Addon 'my own edit' $true
  $null = Run-Un @('-Parts', 'all', '-Yes')
  Check 'add-on: a changed add-on file is kept' (Test-Path (D 'course\.opencode\plugins\free-ai-switch.js')) (Out)
  Plant-Addon '' $true
  $null = Run-Un @('-Parts', 'rstudio', '-Yes')
  Check 'add-on: OpenCode not removed (rstudio only) -> the add-on stays' (Test-Path (D 'course\.opencode\plugins\free-ai-switch.js')) (Out)
  Plant-Addon '' $false
  $null = Run-Un @('-Parts', 'all', '-Yes')
  Check 'add-on: OpenCode not the setup''s -> the add-on stays' (Test-Path (D 'course\.opencode\plugins\free-ai-switch.js')) (Out)

  # 2b. -RemoveCourse with -Yes deletes the course folder (a variable of the same name, in other letters, had overwritten
  #     the switch: PowerShell names ignore case; found 2026-11-15). A folder the setup put on PATH goes once it is empty
  #     (VM 2026-11-15: uv's .local\bin stayed, and so did its PATH entry); one holding anything else stays.
  Make-State
  foreach ($d in 'localbin', 'keepbin', 'ownbin') { New-Item -ItemType Directory -Force -Path (D $d) | Out-Null }
  Set-Content -LiteralPath (D 'localbin\uv2.exe') -Value 'x'; Set-Content -LiteralPath (D 'keepbin\other.exe') -Value 'x'
  Add-Content -LiteralPath (Join-Path $state 'installed.tsv') -Value @("core`tfile`t$(D 'localbin\uv2.exe')", "core`tpath`t$(D 'localbin')", "core`tpathdir`t$(D 'localbin')", "core`tpath`t$(D 'keepbin')", "core`tpathdir`t$(D 'keepbin')", "core`tpath`t$(D 'ownbin')") -Encoding UTF8
  $code = Run-Un @('-Parts', 'all', '-Yes', '-RemoveCourse')
  Check 'all -RemoveCourse: exit 0' ($code -eq 0) "exit $code $(Out)"
  Check 'all -RemoveCourse: the course folder is deleted' (-not (Test-Path (D 'course'))) (Out)
  Check 'all: a PATH folder the setup made, empty now, is removed' (-not (Test-Path (D 'localbin'))) (Out)
  Check 'all: a PATH folder holding something else stays' (Test-Path (D 'keepbin\other.exe'))
  Check 'all: an empty PATH folder the student already had stays (no pathdir record; d-c97c73)' (Test-Path (D 'ownbin'))
  Check 'all -RemoveCourse: something that was here before is untouched' (Test-Path (D 'was-here-before\keep.txt'))

  # 2c. winget says "no installed package found" (-1978335212) for Node.js although it is installed (VM 2026-11-15):
  #     one more try, then the entry winget wrote into Windows' list of programs; with no such entry it stays a FAIL
  $arp = "HKCU:\Software\MetaScienceUninstallTest-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
  $env:MS_TEST_FAKE_EXIT = 'uninstall --id OpenJS.NodeJS.LTS=-1978335212'; $env:MS_TEST_ARP_ROOT = $arp
  try {
    New-Item -Path "$arp\OpenJS.NodeJS.LTS_Microsoft.Winget.Source_8wekyb3d8bbwe" -Force | Out-Null
    Make-State; $code = Run-Un @('-Parts', 'node', '-Yes'); $log = LogOf
    Check 'node not found by id: tried twice, then by its entry in the programs list' (([regex]::Matches($log, 'would run: winget uninstall --id OpenJS\.NodeJS\.LTS')).Count -eq 2 -and $log -match 'would run: winget uninstall --product-code OpenJS\.NodeJS\.LTS_Microsoft\.Winget\.Source_8wekyb3d8bbwe') $log
    Check 'node not found by id, removed by its entry: exit 0, no FAIL, record forgets it' ($code -eq 0 -and (Out) -notmatch 'FAIL' -and -not ((Rec) -match '^node')) "exit $code $(Out)"
    Remove-Item -LiteralPath $arp -Recurse -Force
    Make-State; $code = Run-Un @('-Parts', 'node', '-Yes')
    Check 'node not found and no entry in the programs list: still a FAIL, record keeps it' ($code -ne 0 -and (Out) -match 'FAIL\s+OpenJS\.NodeJS\.LTS' -and ((Rec) -match '^node')) "exit $code $(Out)"
  } finally { Remove-Item Env:\MS_TEST_FAKE_EXIT, Env:\MS_TEST_ARP_ROOT -ErrorAction SilentlyContinue; Remove-Item -LiteralPath $arp -Recurse -Force -ErrorAction SilentlyContinue }

  # 3. asked: pick 2 (R), keep the course folder, confirm
  Make-State
  $code = Run-Un @() @('2', '', 'y')
  Check 'asked: lists only recorded parts, in order' ((Out) -match '1\. RStudio' -and (Out) -match '2\. R and the course R packages \(2 R packages\)' -and (Out) -match '5\. The AI assistant')
  Check 'asked: R removed, RStudio untouched' ((LogOf) -match 'RProject\.R' -and (Test-Path (D 'rstudio')))
  Check 'asked: removing R also drops RStudio from the parts (RStudio needs R)' ((Get-Content (Join-Path $state 'parts.txt') -Raw).Trim() -eq 'quarto python node')
  Check 'asked: course folder kept on Enter' (Test-Path (D 'course\my-notes.txt'))

  # 4. asked: the course folder goes only on DELETE (exact, capitals)
  Make-State
  $null = Run-Un @() @('', 'delete', 'y')
  Check 'course: "delete" in small letters keeps it' (Test-Path (D 'course\my-notes.txt'))
  Make-State
  $null = Run-Un @() @('', 'DELETE', 'y')
  Check 'course: DELETE removes it' (-not (Test-Path (D 'course')))
  Check 'course: nothing else removed with it' ((Test-Path (D 'rstudio')) -and (Test-Path (Join-Path $state 'pack')))

  # 5. answers that must remove nothing
  Make-State
  $code = Run-Un @() @('1', '', 'n')
  Check 'confirm no: nothing removed' ((Test-Path (D 'rstudio')) -and $code -eq 0)
  $code = Run-Un @() @('', '')
  Check 'Enter at the list: nothing removed' ((Test-Path (D 'rstudio')) -and (Out) -match 'Nothing was removed')
  $code = Run-Un @() @('9')
  Check 'a number not in the list: nothing removed, exit 2' ((Test-Path (D 'rstudio')) -and $code -eq 2)
  $code = Run-Un @('-Parts', 'rstudoi', '-Yes')
  Check 'unknown part: nothing removed, exit 2' ((Test-Path (D 'rstudio')) -and $code -eq 2)
  $code = Run-Un @('-Yes')
  Check '-Yes without -Parts: nothing removed, exit 2' ((Test-Path (D 'rstudio')) -and $code -eq 2)
  $code = Run-Un @('-Parts', 'all', '-Yes', '-DryRun')
  Check '-DryRun: nothing removed' ((Test-Path (D 'rstudio')) -and (Test-Path (Join-Path $state 'pack')) -and $code -eq 0)

  # 6. no record (older setups): only the pack and its update task are offered
  Make-State -NoRecord
  $code = Run-Un @() @('', '')
  Check 'no record: says so and offers only the AI part (pack, update)' ((Out) -match 'no record' -and (Out) -match '1\. The AI assistant' -and (Out) -notmatch '(?m)^\s*2\. ') (Out)

  # 9. only the AI part while RStudio stays: the pack (which holds the uninstall) stays, so the student can remove
  #    RStudio later; the daily update task of older setups goes in EVERY uninstall (owner directive 2026-11-24:
  #    nothing of ours runs in the background); a later run with all removes everything
  Make-State
  Set-Content -LiteralPath (Join-Path $state 'installed.tsv') -Encoding UTF8 -Value @("rstudio`tdir`t$(D 'rstudio')", "rstudio`tfile`t$(D 'rstudio.lnk')",
    "core`tdir`t$(D 'mingit')", "core`tfile`t$(D 'uv.exe')", "core`tpack`t$(Join-Path $state 'pack')", "core`ttask`tMetaScience pack update", "course`tdir`t$(D 'course')")
  $code = Run-Un @('-Parts', 'ai', '-Yes')
  Check 'ai only, RStudio stays: exit 0' ($code -eq 0) "exit $code $(Out)"
  Check 'ai only, RStudio stays: the rest of the AI part removed' (-not (Test-Path (D 'mingit')) -and -not (Test-Path (D 'uv.exe')))
  Check 'ai only, RStudio stays: RStudio and the pack stay' ((Test-Path (D 'rstudio')) -and (Test-Path (Join-Path $state 'pack')))
  Check 'ai only, RStudio stays: the old daily update task is removed anyway' ((LogOf) -match 'would run: schtasks\.exe /delete /tn "MetaScience pack update" /f') (LogOf)
  Check 'ai only, RStudio stays: record still lists RStudio and the pack, not the task' (((Rec) -match '^rstudio\t').Count -eq 2 -and ((Rec) -match '^core\tpack\t').Count -eq 1 -and ((Rec) -match '^core\ttask\t').Count -eq 0 -and -not ((Rec) -match 'mingit')) ((Rec) -join ' | ')
  Check 'ai only, RStudio stays: says the pack stays' ((Out) -match 'The course pack stays until the other parts are removed') (Out)
  $code = Run-Un @('-Parts', 'all', '-Yes')
  Check 'ai only, then all: RStudio, the pack and the state folder gone' ($code -eq 0 -and -not (Test-Path (D 'rstudio')) -and -not (Test-Path $state) -and (Test-Path (D 'course\my-notes.txt'))) "exit $code $(Out)"

  # 8a. the uninstaller started directly also takes the setup's word, -Components
  Make-State
  $code = Run-Un @('-Components', 'rstudio', '-Yes')
  Check 'direct, -Components rstudio: RStudio gone, the rest stays' ($code -eq 0 -and -not (Test-Path (D 'rstudio')) -and (Test-Path $state)) "exit $code $(Out)"
  Make-State
  $code = Run-Un @('-Yes')
  Check '-Yes without parts: the message names -Components, the word install-windows.cmd takes' ($code -eq 2 -and (Out) -match '-Components') "exit $code $(Out)"

  # 8. the real route, from an installed pack: Windows cannot delete a folder a window works in (install-windows.cmd
  #    works in the pack folder), so the setup runs a copy from the temp folder and the rest goes when the window closes
  #    ('cmd, -Uninstall not first': the cmd must find -Uninstall in any place, not only as the first word)
  # 'powershell -Parts' / 'cmd -Parts': the uninstaller's own word for it works through the setup too (it was ignored, and
  #  the uninstaller then asked for -Parts again: a loop; found 2026-11-13)
  # the setup's own start may put OpenCode's folder on the PATH and record it; the record then kept the state folder, and
  # the student who uninstalls got a new PATH entry (found 2026-12-24). So the uninstall comes before those lines.
  $src = Get-Content -LiteralPath (Join-Path $root 'setup-windows.ps1') -Raw
  $iUn = [regex]::Match($src, '(?m)^if \(\$Uninstall\) \{').Index; $iPath = [regex]::Match($src, '(?m)^(Repair-UserPath|Add-UserPath)\b').Index
  Check 'the setup starts the uninstall before it touches the PATH' ($iUn -gt 0 -and $iPath -gt 0 -and $iUn -lt $iPath) "uninstall at $iUn, PATH at $iPath"
  $pathBefore = (Get-Item 'HKCU:\Environment').GetValue('Path', '', 'DoNotExpandEnvironmentNames')   # read only
  foreach ($route in 'powershell', 'cmd', 'cmd, -Uninstall not first', 'powershell -Parts', 'cmd -Parts') {
    Make-State
    $pack = Join-Path $state 'pack'
    foreach ($f in 'install-windows.cmd', 'setup-windows.ps1', 'VERSION') { Copy-Item -LiteralPath (Join-Path $root $f) -Destination $pack }
    Copy-Item -LiteralPath (Join-Path $root 'lib\uninstall-windows.ps1') -Destination (Join-Path $pack 'lib')
    Set-Content -LiteralPath (Join-Path $state 'installed.tsv') -Value @("core`tpack`t$pack") -Encoding UTF8
    $in = D 'in.txt'; Set-Content -LiteralPath $in -Value @('', '') -Encoding ASCII
    $argv = if ($route -eq 'cmd') { @('/c', "`"`"$pack\install-windows.cmd`" -Uninstall -Components ai -Yes`"") }
            elseif ($route -eq 'cmd -Parts') { @('/c', "`"`"$pack\install-windows.cmd`" -Uninstall -Parts ai -Yes`"") }
            elseif ($route -eq 'powershell -Parts') { @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$pack\setup-windows.ps1`"", '-Uninstall', '-Parts', 'ai', '-Yes') }
            elseif ($route -like 'cmd*') { @('/c', "`"`"$pack\install-windows.cmd`" -Yes -Uninstall -Components ai`"") }
            else { @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$pack\setup-windows.ps1`"", '-Uninstall', '-Components', 'ai', '-Yes') }
    $exe = if ($route -like 'cmd*') { 'cmd.exe' } else { 'powershell.exe' }
    $p = Start-Process -FilePath $exe -ArgumentList $argv -WorkingDirectory $(if ($route -like 'cmd*') { $env:TEMP } else { $env:USERPROFILE }) `
         -RedirectStandardInput $in -RedirectStandardOutput (D 'out.txt') -RedirectStandardError (D 'err.txt') -PassThru -WindowStyle Hidden
    $null = $p.Handle; $p.WaitForExit()
    for ($i = 0; $i -lt 12 -and (Test-Path -LiteralPath $state); $i++) { Start-Sleep -Seconds 5 }   # the later removal
    $o = (Get-Content -LiteralPath (D 'out.txt') -Raw) + (Get-Content -LiteralPath (D 'err.txt') -Raw)
    Check "uninstall started with $route from the installed pack: the pack and the state folder are gone" (-not (Test-Path -LiteralPath $state)) $o
    Check "uninstall started with $route : no FAIL line, no 'batch file cannot be found'" ($o -notmatch 'FAIL' -and $o -notmatch 'cannot be found') $o
    Check "uninstall started with $route : exit code 0 passed on" ($p.ExitCode -eq 0) "exit $($p.ExitCode)"
  }
  Check 'uninstall through the setup: the PATH of this account is as it was' ($pathBefore -ceq (Get-Item 'HKCU:\Environment').GetValue('Path', '', 'DoNotExpandEnvironmentNames'))
  # 8b. -RemoveCourse reaches the uninstaller through the setup (it was not passed on; found 2026-11-15)
  Make-State
  $pack = Join-Path $state 'pack'
  foreach ($f in 'install-windows.cmd', 'setup-windows.ps1', 'VERSION') { Copy-Item -LiteralPath (Join-Path $root $f) -Destination $pack }
  Copy-Item -LiteralPath (Join-Path $root 'lib\uninstall-windows.ps1') -Destination (Join-Path $pack 'lib')
  Set-Content -LiteralPath (Join-Path $state 'installed.tsv') -Value @("core`tpack`t$pack", "course`tdir`t$(D 'course')") -Encoding UTF8
  $in = D 'in.txt'; Set-Content -LiteralPath $in -Value @('', '') -Encoding ASCII
  $p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$pack\setup-windows.ps1`"", '-Uninstall', '-Components', 'ai', '-Yes', '-RemoveCourse') `
       -WorkingDirectory $env:USERPROFILE -RedirectStandardInput $in -RedirectStandardOutput (D 'out.txt') -RedirectStandardError (D 'err.txt') -PassThru -WindowStyle Hidden
  $null = $p.Handle; $p.WaitForExit()
  for ($i = 0; $i -lt 12 -and (Test-Path -LiteralPath $state); $i++) { Start-Sleep -Seconds 5 }
  Check 'setup -Uninstall -RemoveCourse -Yes: the course folder is deleted' (-not (Test-Path (D 'course'))) ((Get-Content -LiteralPath (D 'out.txt') -Raw) + (Get-Content -LiteralPath (D 'err.txt') -Raw))

  # 10. VS Code (added 2026-11-16): its add-ons go with VS Code's own command, before VS Code itself; the parts follow
  Make-State
  New-Item -ItemType Directory -Force -Path (D 'dotvscode') | Out-Null
  Set-Content -LiteralPath (Join-Path $state 'parts.txt') -Value 'r rstudio quarto python node vscode' -Encoding ASCII
  Add-Content -LiteralPath (Join-Path $state 'installed.tsv') -Encoding UTF8 -Value @("vscode`tvsext`tsst-dev.opencode", "vscode`tvsext`tms-python.python",
    "vscode`tvsext`tms-python.vscode-pylance", "vscode`twinget`tMicrosoft.VisualStudioCode", "vscode`tdir`t$(D 'dotvscode')")
  $code = Run-Un @('-Parts', 'vscode', '-Yes'); $log = LogOf
  Check 'vscode: exit 0' ($code -eq 0) "exit $code $(Out)"
  Check 'vscode: each recorded add-on removed with VS Code''s own command' (([regex]::Matches($log, 'would run: code --uninstall-extension (sst-dev\.opencode|ms-python\.python|ms-python\.vscode-pylance)')).Count -eq 3) $log
  Check 'vscode: the add-ons before VS Code itself' ($log.IndexOf('--uninstall-extension') -ge 0 -and $log.IndexOf('--uninstall-extension') -lt $log.IndexOf('Microsoft.VisualStudioCode')) $log
  Check 'vscode: VS Code removed by winget (exact id), its folder too' ($log -match 'would run: winget uninstall --id Microsoft\.VisualStudioCode --exact' -and -not (Test-Path (D 'dotvscode')))
  Check 'vscode: everything else untouched' ((Test-Path (D 'rstudio')) -and (Test-Path (D 'mingit')) -and (Test-Path (Join-Path $state 'pack')))
  Check 'vscode: record and parts no longer list it' (-not ((Rec) -match '^vscode') -and (Get-Content (Join-Path $state 'parts.txt') -Raw).Trim() -eq 'r rstudio quarto python node') ((Rec) -join ' | ')
  Make-State
  $code = Run-Un @() @('', '')
  Check 'vscode: not offered when the setup did not add anything to VS Code' ((Out) -notmatch 'VS Code') (Out)

  # 10b. VS Code was here before and is gone now: only the add-on folders the setup recorded are deleted
  Make-State
  $vsc = D 'vsc'; foreach ($d in 'sst-dev.opencode-1.0.0', 'ms-python.python-2026.10.0', 'someone.mine-1.0.0') { New-Item -ItemType Directory -Force -Path (Join-Path $vsc "ext\$d") | Out-Null }
  Add-Content -LiteralPath (Join-Path $state 'installed.tsv') -Encoding UTF8 -Value @("vscode`tvsext`tsst-dev.opencode", "vscode`tvsext`tms-python.python")
  $env:MS_TEST_CODE_DIR = $vsc; $env:MS_TEST_NO_CODE = '1'
  try { $code = Run-Un @('-Parts', 'vscode', '-Yes'); $log = LogOf } finally { Remove-Item Env:\MS_TEST_CODE_DIR, Env:\MS_TEST_NO_CODE -ErrorAction SilentlyContinue }
  Check 'vscode gone: exit 0, the recorded add-on folders deleted' ($code -eq 0 -and -not (Test-Path (Join-Path $vsc 'ext\sst-dev.opencode-1.0.0')) -and -not (Test-Path (Join-Path $vsc 'ext\ms-python.python-2026.10.0'))) "exit $code $(Out)"
  Check 'vscode gone: an add-on the student added stays' (Test-Path (Join-Path $vsc 'ext\someone.mine-1.0.0'))
  Check 'vscode gone: VS Code itself was not the setup''s, so winget is not asked' ($log -notmatch 'VisualStudioCode') $log

  # 10c. VS Code is gone and another editor built from VS Code (Cursor and others) owns "code" on PATH: that editor's
  # command is never run (it would remove ITS add-ons of the same name); the recorded VS Code folders are deleted instead
  Make-State
  $vsc = D 'vsc'; foreach ($d in 'sst-dev.opencode-1.0.0', 'ms-python.python-2026.10.0') { New-Item -ItemType Directory -Force -Path (Join-Path $vsc "ext\$d") | Out-Null }
  Add-Content -LiteralPath (Join-Path $state 'installed.tsv') -Encoding UTF8 -Value @("vscode`tvsext`tsst-dev.opencode", "vscode`tvsext`tms-python.python")
  $fork = D 'fork'; New-Item -ItemType Directory -Force -Path $fork, (D 'nolocal'), (D 'nopf') | Out-Null
  Set-Content -LiteralPath (Join-Path $fork 'code.cmd') -Encoding ASCII -Value @('@echo off', "echo %* >> `"$(D 'fork-calls.txt')`"", 'if "%1"=="--help" (echo Cursor 1.2.3& exit /b 0)', 'echo other editor')
  $keep = @{ Path = $env:Path; LOCALAPPDATA = $env:LOCALAPPDATA; ProgramFiles = $env:ProgramFiles }
  $env:MS_TEST_CODE_DIR = $vsc; $env:Path = "$fork;$env:Path"; $env:LOCALAPPDATA = D 'nolocal'; $env:ProgramFiles = D 'nopf'
  try { $code = Run-Un @('-Parts', 'vscode', '-Yes') } finally {
    Remove-Item Env:\MS_TEST_CODE_DIR -ErrorAction SilentlyContinue; $env:Path = $keep.Path; $env:LOCALAPPDATA = $keep.LOCALAPPDATA; $env:ProgramFiles = $keep.ProgramFiles }
  $forkCalls = @(if (Test-Path (D 'fork-calls.txt')) { Get-Content (D 'fork-calls.txt') })
  Check "another editor's code, no VS Code: that editor's command not used for the add-ons" (@($forkCalls -match 'uninstall-extension|list-extensions').Count -eq 0) ($forkCalls -join '; ')
  Check "another editor's code, no VS Code: the recorded VS Code add-on folders deleted" ($code -eq 0 -and -not (Test-Path (Join-Path $vsc 'ext\sst-dev.opencode-1.0.0')) -and -not (Test-Path (Join-Path $vsc 'ext\ms-python.python-2026.10.0'))) "exit $code $(Out)"

  # 11. TEMP and TMP, which the setup set to Windows' short name for the same folder (Use-PlainTemp, d-428c3c): set back
  # when they still name that folder, left alone when the student chose another since. Fake mode reads this account's
  # real settings and only logs what it would write.
  $hk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
  $curTemp = if ($hk) { [string]$hk.GetValue('TEMP', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) } else { '' }
  if ($hk) { $hk.Close() }
  $curTmp = [Environment]::GetEnvironmentVariable('TMP', 'User')
  if ($curTemp -and $curTmp) {
    $tempDir = [Environment]::ExpandEnvironmentVariables($curTemp)
    $oldTemp = if ($curTemp -match '%') { $tempDir } else { (New-Object -ComObject Scripting.FileSystemObject).GetFolder($tempDir).ShortPath }
    Make-State; New-Item -ItemType Directory -Force -Path (D 'elsewhere') | Out-Null
    Add-Content -LiteralPath (Join-Path $state 'installed.tsv') -Encoding UTF8 -Value @("quarto`tenv`tTEMP=$oldTemp", "quarto`tenv`tTMP=$(D 'elsewhere')")
    $code = Run-Un @('-Parts', 'quarto', '-Yes'); $log = LogOf
    Check 'temp folder: TEMP, still the same folder under another name, is set back' ($code -eq 0 -and $oldTemp -ne $curTemp -and $log -match [regex]::Escape("would set TEMP back to: $oldTemp")) "exit $code $(Out)"
    Check 'temp folder: TMP, now another folder, is left alone' ($log -notmatch 'would set TMP back' -and $log -match 'TMP is .* left as it is') $log
    Check 'temp folder: both records gone' (-not ((Rec) -match "`tenv`t")) ((Rec) -join ' | ')
  } else { Check 'temp folder: this account has TEMP and TMP settings to test with' $false 'none found' }

  # 12. the setup's Use-PlainTemp, on stand-in settings: a temporary folder with non-English letters gets its short
  # name and a record; one in plain letters, a dry run, and a setup without Quarto or R are left alone
  $tokens = $null; $errs = $null
  $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'setup-windows.ps1'), [ref]$tokens, [ref]$errs)
  $def3 = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in 'Use-PlainTemp', 'Plain-Path', 'Record-Install', 'Log' }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
  $acc = Join-Path $work ('Jos' + [char]0xE9 + '_M' + [char]0xFC + 'ller\Temp'); New-Item -ItemType Directory -Force -Path $acc | Out-Null
  $short = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($acc).ShortPath
  $pt = Join-Path $work 'ptstate'
  $stub3 = "function Has-Part(`$p) { `$global:parts -contains `$p }; function Get-UserEnvRaw(`$n) { `$global:ue[`$n] }; function Set-UserEnvRaw(`$n, `$v) { `$global:ue[`$n] = `$v }; function Say(`$m) {}; function Warn(`$a, `$b) { `$global:warned += `$b }"
  $envKeep = @{ TEMP = $env:TEMP; TMP = $env:TMP }
  try {
    $r = & ([scriptblock]::Create("$def3`n$stub3`n`$StateDir = '$pt'; `$LogFile = '$work\pt.log'; `$global:warned = @()
      `$global:ue = @{ TEMP = '$acc'; TMP = 'C:\PlainTemp' }; `$global:parts = @('quarto'); `$global:DryRun = `$true; Use-PlainTemp; `$dry = `$global:ue.TEMP
      `$global:parts = @('python'); `$global:DryRun = `$false; Use-PlainTemp; `$noq = `$global:ue.TEMP
      `$global:parts = @('quarto'); Use-PlainTemp
      @(`$dry, `$noq, `$global:ue.TEMP, `$global:ue.TMP, `$env:TEMP, `$global:warned.Count)"))
  } finally { $env:TEMP = $envKeep.TEMP; $env:TMP = $envKeep.TMP; foreach ($g in 'parts', 'ue', 'warned', 'DryRun') { Remove-Variable -Scope Global -Name $g -ErrorAction SilentlyContinue } }
  $tl = @(if (Test-Path -LiteralPath (Join-Path $pt 'installed.tsv')) { Get-Content -LiteralPath (Join-Path $pt 'installed.tsv') -Encoding UTF8 })
  Check 'Use-PlainTemp: dry run and a setup without Quarto or R change nothing' ($r[0] -eq $acc -and $r[1] -eq $acc) ($r -join ' | ')
  Check "Use-PlainTemp: TEMP with non-English letters gets Windows' short name (in plain letters), here and for new programs" ($short -notmatch '[^\x00-\x7F]' -and $r[2] -eq $short -and $r[4] -eq $short) ($r -join ' | ')
  Check 'Use-PlainTemp: TMP in plain letters is left alone; no warning' ($r[3] -eq 'C:\PlainTemp' -and $r[5] -eq 0) ($r -join ' | ')
  Check 'Use-PlainTemp: the old setting is recorded for the uninstall' ($tl.Count -eq 1 -and $tl[0] -eq "quarto`tenv`tTEMP=$acc") ($tl -join ' | ')

  # 13. the setup's Use-QuartoPlainPath, on a stand-in user PATH: a Quarto folder with non-English letters is started
  # through its short name. The setup's own PATH entry for it is replaced; an entry the student made stays (the
  # uninstall could not put it back), with the short name in front of it so that one is found first.
  $def4 = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in 'Use-QuartoPlainPath', 'Plain-Path', 'Plain-Alias', 'Own-PlainHome', 'Add-UserPath', 'Split-PathList', 'Record-Install', 'Log' }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
  $qbin = Join-Path $work ('Jos' + [char]0xE9 + '_M' + [char]0xFC + 'ller\Quarto\bin'); New-Item -ItemType Directory -Force -Path $qbin | Out-Null
  Set-Content -LiteralPath (Join-Path $qbin 'quarto.cmd') -Value '@echo off' -Encoding ASCII
  $qshort = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($qbin).ShortPath
  $stub4 = "function Has-Part(`$p) { `$p -eq 'quarto' }; function Have(`$c) { `$true }; function Get-UserPathRaw { `$global:up }; function Set-UserPathRaw(`$v) { `$global:up = `$v }; function Say(`$m) {}; function Warn(`$a, `$b) {}"
  $pathKeep = $env:Path; $res4 = @{}
  foreach ($case in 'student', 'setup') {
    $qs = Join-Path $work "qstate-$case"; New-Item -ItemType Directory -Force -Path $qs | Out-Null
    if ($case -eq 'setup') { Set-Content -LiteralPath (Join-Path $qs 'installed.tsv') -Value "quarto`tpath`t$qbin" -Encoding UTF8 }
    try {
      $env:Path = "$qbin;$pathKeep"
      $res4[$case] = & ([scriptblock]::Create("$def4`n$stub4`n`$StateDir = '$qs'; `$LogFile = '$work\q.log'; `$DryRun = `$false; `$script:RunStart = Get-Date
        `$global:up = 'C:\Other;$qbin'; Use-QuartoPlainPath; `$global:up"))
    } finally { $env:Path = $pathKeep; Remove-Variable -Scope Global -Name up -ErrorAction SilentlyContinue }
  }
  $stu = @("$($res4.student)" -split ';'); $set = @("$($res4.setup)" -split ';')
  Check "Use-QuartoPlainPath: the student's own Quarto entry stays, with the short name in front of it" ($qshort -notmatch '[^\x00-\x7F]' -and $stu[0] -eq $qshort -and $stu -contains $qbin -and $stu -contains 'C:\Other') "$($res4.student)"
  Check "Use-QuartoPlainPath: the setup's own entry is replaced by the short name" ($set -notcontains $qbin -and $set -contains $qshort -and $set -contains 'C:\Other') "$($res4.setup)"

  # 7. the setup's own Record-Install: one line per thing, no duplicates, nothing in a dry run
  $tokens = $null; $errs = $null
  $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'setup-windows.ps1'), [ref]$tokens, [ref]$errs)
  $def = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in 'Record-Install', 'Log' }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
  $rs = Join-Path $work 'recstate'
  & ([scriptblock]::Create("$def`n`$StateDir = '$rs'; `$LogFile = '$work\r.log'; `$DryRun = `$false; Record-Install 'quarto' 'dir' 'C:\x'; Record-Install 'quarto' 'dir' 'C:\x'; Record-Install 'r' 'rpkg' 'irr'"))
  & ([scriptblock]::Create("$def`n`$StateDir = '$rs'; `$LogFile = '$work\r.log'; `$DryRun = `$true; Record-Install 'node' 'winget' 'X'"))
  $lines = @(Get-Content -LiteralPath (Join-Path $rs 'installed.tsv'))
  Check 'Record-Install: tab-separated lines, no duplicate, nothing in a dry run' ($lines.Count -eq 2 -and $lines[0] -eq "quarto`tdir`tC:\x" -and $lines[1] -eq "r`trpkg`tirr") ($lines -join ' | ')
  # Add-UserPath records 'pathdir' only for a folder made during this run (d-c97c73); the PATH itself is a stand-in
  $def2 = ($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in 'Record-Install', 'Log', 'Add-UserPath', 'Split-PathList' }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
  $pd = Join-Path $work 'pdstate'; $old = Join-Path $work 'pd-old'; $new = Join-Path $work 'pd-new'
  New-Item -ItemType Directory -Force -Path $old | Out-Null
  $stub = "`$script:fakePath = ''; function Get-UserPathRaw { `$script:fakePath }; function Set-UserPathRaw(`$v) { `$script:fakePath = `$v }; function Say(`$m) {}"
  $envSave = $env:Path
  try {
    & ([scriptblock]::Create("$def2`n$stub`n`$StateDir = '$pd'; `$LogFile = '$work\pd.log'; `$DryRun = `$false
      `$script:RunStart = (Get-Date).AddHours(1); Add-UserPath '$old' 'core'
      `$script:RunStart = (Get-Date).AddSeconds(-2); New-Item -ItemType Directory -Force -Path '$new' | Out-Null; Add-UserPath '$new' 'core'"))
  } finally { $env:Path = $envSave }
  $pl = @(Get-Content -LiteralPath (Join-Path $pd 'installed.tsv'))
  Check 'Add-UserPath: a folder made in this run gets a pathdir record' ($pl -contains "core`tpathdir`t$new") ($pl -join ' | ')
  Check 'Add-UserPath: a folder that was here before gets none (both get a path record)' ($pl -notcontains "core`tpathdir`t$old" -and $pl -contains "core`tpath`t$old" -and $pl -contains "core`tpath`t$new") ($pl -join ' | ')
  # the record of the setup's .Renviron change (fix_rlib.R) goes with it: a full uninstall must leave no state folder (review 2026-12-10)
  Make-State -NoRecord
  New-Item -ItemType Directory -Force -Path (Join-Path $state 'pack') | Out-Null
  Set-Content -LiteralPath (Join-Path $state 'installed.tsv') -Value @("r`trenviron`tR_LIBS_USER", "core`tpack`t$(Join-Path $state 'pack')") -Encoding UTF8
  $null = Run-Un @('-Components', 'all', '-Yes')
  Check 'uninstall: the renviron record goes, and with nothing else left the state folder goes' (-not (Test-Path -LiteralPath $state)) ((Rec) -join ' | ')
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally {
  foreach ($v in 'MS_STATE_DIR', 'MS_TEST_FAKE_UNINSTALL') { Remove-Item "Env:\$v" -ErrorAction SilentlyContinue }
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"RESULT pass=$pass fail=$fail"
if ($fail) { exit 1 }
