# Names out of what a Windows student sends (production 2026-11-30: a 3-letter Chinese user name stayed in an
# uploaded report). Tested as a class: every sender (setup-windows.ps1 Scrub-Text for the report and Scrub for each
# result line, install.ps1 Remove-Names for both of its messages) x every name shape (Chinese 3 letters, Chinese 2,
# accented, plain English) x every form the name takes in a log (bare, escaped \uXXXX, C:\Users\..., C:/Users/...,
# JSON's C:\\Users\\..., /Users/...), plus the rule that a short English name is left (it would hit ordinary words).
#   powershell -ExecutionPolicy Bypass -File tests\names.ps1 [-Root <folder>]   (another folder = the old code)
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$pass = 0; $fail = 0
function Check($name, $ok, $detail = '') { if ($ok) { $script:pass++ } else { $script:fail++; "FAIL $name  $detail" } }
function Lift($file, [string[]]$names) {
  $t = $null; $e = $null
  $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root $file), [ref]$t, [ref]$e)
  $ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in $names }, $true) |
    ForEach-Object { $_.Extent.Text -replace '^\s*function\s+', 'function global:' }
}
foreach ($d in (Lift 'setup-windows.ps1' @('Scrub-Text', 'Scrub'))) { Invoke-Expression $d }
foreach ($d in (Lift 'install.ps1' @('Remove-Names'))) { Invoke-Expression $d }
# the old code had no Scrub-Text: its report upload did this inline (Send-Log), kept here to watch it fail
if (-not (Get-Command Scrub-Text -ErrorAction SilentlyContinue)) {
  function global:Scrub-Text($t) { $t = "$t" -replace [regex]::Escape($env:USERPROFILE), '~'
    foreach ($w in @($env:USERNAME, $env:COMPUTERNAME)) { if ($w -and $w.Length -ge 4) { $t = $t -replace [regex]::Escape($w), '<name>' } }; $t }
}
if (-not (Get-Command Remove-Names -ErrorAction SilentlyContinue)) {
  function global:Remove-Names($t) { $t = "$t" -replace [regex]::Escape($env:USERPROFILE), '~'
    foreach ($w in @($env:USERNAME, $env:COMPUTERNAME)) { if ($w -and $w.Length -ge 4) { $t = $t -replace [regex]::Escape($w), '<name>' } }; $t }
}
$saved = @{ u = $env:USERNAME; c = $env:COMPUTERNAME; p = $env:USERPROFILE }
$cn3 = -join [char[]](0x6bb5, 0x542f, 0x6df3); $cn2 = -join [char[]](0x738b, 0x82b3)
$jur = 'J' + [char]0xFC + 'rg'                       # 4 letters, one accented
$esc = { param($w) -join ($w.ToCharArray() | ForEach-Object { '\u{0:x4}' -f [int]$_ }) }
try {
  foreach ($nm in @($cn3, $cn2, $jur, 'annabel')) {
    $env:USERNAME = $nm; $env:COMPUTERNAME = 'DESKTOP-' + $nm.ToUpper(); $env:USERPROFILE = "C:\Users\$nm"
    $forms = [ordered]@{
      'bare'        = "OpenCode said: $nm could not"
      'escaped'     = "bad file reference: ""{file:C:/Users/$(& $esc $nm)/.config/k.key}"""
      'backslash'   = "log: C:\Users\$nm\AppData\Local\Temp\x.log"
      'forward'     = "C:/Users/$nm/.config/metascience/keys/openrouter.key does not exist"
      'json'        = '{"path":"C:\\Users\\' + $nm + '\\MetaScience"}'
      'other-folder'= "R library D:\Data\$nm and /Users/$nm/x"
    }
    foreach ($f in $forms.Keys) {
      if ($f -eq 'escaped' -and $nm -notmatch '[^\x00-\x7f]') { continue }   # JSON escapes only letters outside English
      foreach ($fn in 'Scrub-Text', 'Scrub', 'Remove-Names') {
        $out = & $fn $forms[$f]
        $left = ($out.Contains($nm) -and $f -ne 'other-folder') -or $out.Contains((& $esc $nm)) -or ($f -eq 'other-folder' -and $out -match '/Users/' -and $out.Contains("/Users/$nm"))
        if ($nm -eq 'annabel' -or $nm.Length -ge 4 -or $f -ne 'other-folder') { Check "$fn removes $f ($($nm.Length) letters)" (-not $left) $out }
      }
    }
  }
  # a home folder outside C:\Users with a short English name: every form of the folder goes (review 2026-11-30: the
  # JSON form D:\\Profiles\\liu kept the name)
  $env:USERNAME = 'liu'; $env:COMPUTERNAME = 'PC'; $env:USERPROFILE = 'D:\Profiles\liu'
  foreach ($s in @('log: D:\Profiles\liu\x.log', 'D:/Profiles/liu/x', '{"p":"D:\\Profiles\\liu\\x"}')) {
    foreach ($fn in 'Scrub-Text', 'Scrub', 'Remove-Names') { $out = & $fn $s; Check "$fn removes a profile outside C:\Users: $s" ($out -notmatch 'liu') $out }
  }
  # a short English name is left in ordinary words (the rule); a short one with other letters is not
  $env:USERNAME = 'bob'; $env:COMPUTERNAME = 'PC'; $env:USERPROFILE = 'C:\Users\bob'
  Check 'a 3-letter English name is left inside ordinary words' ((Scrub-Text 'bobsled ran') -eq 'bobsled ran') (Scrub-Text 'bobsled ran')
  # a Cloudflare account ID (the course settings' Workers AI address, so an OpenCode error line) is never sent (d-97f294)
  $acct = '0123456789abcdef0123456789abcdef'
  foreach ($fn in 'Scrub-Text', 'Scrub', 'Remove-Names') {
    $out = & $fn "Error: https://api.cloudflare.com/client/v4/accounts/$acct/ai/v1/chat/completions failed"
    Check "$fn hides a Cloudflare account ID" (-not $out.Contains($acct) -and $out.Contains('accounts/<account>/ai')) $out
  }
  $env:USERNAME = $cn3
  Check 'Scrub still cuts a result line to 200 characters' ((Scrub ('x' * 300)).Length -eq 200)
} catch {
  # a stop part-way skips every check after it: a failure, never a pass (d-1c5377, tests/ps_try_catch.py)
  Check 'the test ran to its end' $false "stopped at: $_ ($($_.InvocationInfo.PositionMessage))"
} finally { $env:USERNAME = $saved.u; $env:COMPUTERNAME = $saved.c; $env:USERPROFILE = $saved.p }
"names: $pass passed, $fail failed"
if ($fail) { exit 1 }
