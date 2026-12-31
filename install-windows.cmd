@echo off
rem MetaScience course setup for Windows: double-click this file.
cd /d "%~dp0"
if not exist "%~dp0setup-windows.ps1" goto inzip
rem Files from a downloaded zip are marked "from the internet"; unmark this folder's own files so Windows runs them.
set "MS_DIR=%~dp0"
powershell -NoProfile -Command "Get-ChildItem -LiteralPath $env:MS_DIR -Recurse -File | Unblock-File" >nul 2>&1
rem An organisation can forbid scripts on its computers (group policy). Then this setup cannot run here.
set "MS_POL="
for /f "usebackq delims=" %%p in (`powershell -NoProfile -Command "$p = Get-ExecutionPolicy -Scope MachinePolicy; if ($p -eq 'Undefined') { $p = Get-ExecutionPolicy -Scope UserPolicy }; $p"`) do set "MS_POL=%%p"
if /i "%MS_POL%"=="AllSigned" goto managed
if /i "%MS_POL%"=="Restricted" goto managed
rem -Uninstall removes this folder, and with it this file: work outside it (Windows cannot delete a folder a window
rem works in); the uninstaller deletes the folder only after this cmd has ended (MS_FROM_CMD).
rem -Uninstall may come anywhere among the words after the file name, not only first.
set "MS_UNINSTALL="
for %%a in (%*) do if /i "%%~a"=="-Uninstall" set "MS_UNINSTALL=1"
if defined MS_UNINSTALL (
  cd /d "%TEMP%"
  set "MS_FROM_CMD=1"
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-windows.ps1" %*
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-windows.ps1" %*
set "MS_RC=%ERRORLEVEL%"
echo.
echo Press any key to close this window.
pause >nul
exit /b %MS_RC%

:managed
call :send_result "Managed computer" "PowerShell policy %MS_POL% forbids setup scripts"
echo.
echo  This computer is managed by an organisation (for example a university or employer), and its
echo  rules forbid running setup scripts (PowerShell policy: %MS_POL%).
echo  Please use your own laptop for the course, or ask the computer's IT support to install:
echo  Git, Node.js, uv, R, RStudio, Quarto, OpenCode and (optional) VS Code. Show this message to the teacher.
echo.
rem The teacher's log box hears about this stop too (with a yes). The policy forbids script files, not this command.
rem Only Enter or a typed yes sends; anything else does not. No keyboard to answer with (a closed input) is no yes, and
rem set /p cannot tell that from Enter, so PowerShell reads the answer.
powershell -NoProfile -Command "[Console]::Out.Write('  Send a short report to your teacher, so they can see what went wrong? It holds only the message above. Enter = yes, anything else = no. [Y/n] '); $a = [Console]::In.ReadLine(); if (($null -ne $a) -and ($a.Trim() -in '', 'y', 'yes')) { exit 0 }; exit 1"
if errorlevel 1 goto managed_end
powershell -NoProfile -Command "[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; $b = '== installer (install-windows.cmd) ==' + [char]10 + 'FAIL  Managed computer  PowerShell policy %MS_POL% forbids setup scripts'; $u = if ($env:MS_LOG_URL) { $env:MS_LOG_URL.TrimEnd('/') } else { 'https://freeaisetup-logs.giladfel.workers.dev' }; $h = @{ 'x-freeaisetup' = '1' }; if ($env:MS_LOG_ENV) { $h['x-freeaisetup-env'] = $env:MS_LOG_ENV }; try { $r = Invoke-WebRequest -UseBasicParsing -Method Post -Uri ($u + '/upload?platform=windows&version=zip&result=failed') -Headers $h -Body $b -TimeoutSec 60; Write-Host ('  Sent. Your code is ' + ([string]$r.Content).Trim() + '. Tell your teacher this code.') } catch { Write-Host '  Could not send it (no internet?). Show this window to your teacher instead.' }"
:managed_end
echo.
echo Press any key to close this window.
pause >nul
exit /b 3
:inzip
rem Opened from inside the zip: Windows copied only this one file to a temporary folder. Find the zip, unpack it
rem into a new folder next to it (never over an existing one) and start the setup from there (d-1ee3b4).
set "MS_SELF=%~f0"
set "MS_NEXT="
for /f "usebackq delims=" %%n in (`powershell -NoProfile -ExecutionPolicy Bypass -Command "iex ((Get-Content -LiteralPath $env:MS_SELF -Raw) -split ('#MS-ZIP' + '-RECOVER#'))[1]"`) do set "MS_NEXT=%%n"
if not defined MS_NEXT goto inzip_manual
if not exist "%MS_NEXT%" goto inzip_manual
call "%MS_NEXT%" %*
exit /b %ERRORLEVEL%
:inzip_manual
call :send_result "Zip not unpacked" "the setup was started from inside the zip and the zip was not found to unpack it"
echo.
echo  The setup files are still inside the zip file.
echo  Close this window. Right-click metascience-setup.zip, choose "Extract All...", click Extract,
echo  then open the new folder student-setup and double-click install-windows.cmd there.
echo.
echo Press any key to close this window.
pause >nul
exit /b 2

:send_result
rem The anonymous result message of the setup (setup-windows.ps1 Send-Result) for a stop in this file, which comes
rem before the setup can send one (d-adbed1): no name, no log, no ID; MS_NO_COUNT=1 switches it off. It never matters
rem to the student whether it arrives. A policy that forbids script files still allows this command.
if defined MS_NO_COUNT exit /b 0
set "MS_STEP=%~1"
set "MS_WHY=%~2"
powershell -NoProfile -Command "try { [Net.ServicePointManager]::SecurityProtocol = 'Tls12'; $u = if ($env:MS_LOG_URL) { $env:MS_LOG_URL.TrimEnd('/') } else { 'https://freeaisetup-logs.giladfel.workers.dev' }; $h = @{ 'x-freeaisetup' = '1' }; if ($env:MS_LOG_ENV) { $h['x-freeaisetup-env'] = $env:MS_LOG_ENV }; $v = 'installer'; if ($env:MS_DIR -and (Test-Path -LiteralPath (Join-Path $env:MS_DIR 'VERSION'))) { $v = ((Get-Content -LiteralPath (Join-Path $env:MS_DIR 'VERSION') -TotalCount 1) -replace '[^0-9A-Za-z._-]', '') }; $b = [Environment]::OSVersion.Version.Build; $os = 'Windows ' + $(if ($b -ge 22000) { '11' } else { '10' }) + ' ' + $b; $body = @{ v = 1; platform = 'windows'; version = $v; os = $os; arch = [string]$env:PROCESSOR_ARCHITECTURE; outcome = 'failed'; stage = 'installer'; mode = 'installer'; parts = ''; minutes = 0; issues = @(, @('FAIL', [string]$env:MS_STEP, [string]$env:MS_WHY, 'installer')) } | ConvertTo-Json -Depth 4 -Compress; $null = Invoke-WebRequest -UseBasicParsing -Method Post -Uri ($u + '/result') -Headers $h -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 20 } catch {}" >nul 2>&1
exit /b 0

rem ---- PowerShell code read by the :inzip step above; cmd never runs past the exit above ----
#MS-ZIP-RECOVER#
$ErrorActionPreference = 'Stop'
function Say($m) { [Console]::Error.WriteLine($m) }   # stdout carries only the result (the path to run)
try {
  $here = Split-Path -Parent $env:MS_SELF   # e.g. %TEMP%\Temp1_metascience-setup.zip\student-setup
  $zipName = 'metascience-setup.zip'
  foreach ($d in @($here, (Split-Path -Parent $here))) { if ((Split-Path -Leaf $d) -match '^Temp\d+_(.+\.zip)$') { $zipName = $Matches[1] } }
  $roots = @()
  try { $roots += (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path } catch {}
  $roots += @("$env:USERPROFILE\Downloads", "$env:USERPROFILE\Desktop", "$env:USERPROFILE\Documents")
  foreach ($od in @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)) { if ($od) { $roots += @("$od\Downloads", "$od\Desktop", "$od\Documents") } }
  $zip = $roots | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique |
    ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter $zipName -File -ErrorAction SilentlyContinue } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if (-not $zip) { exit 1 }
  $base = Join-Path $zip.DirectoryName ([IO.Path]::GetFileNameWithoutExtension($zip.Name)); $dest = $base; $n = 2
  while (Test-Path -LiteralPath $dest) { $dest = "$base ($n)"; $n++ }   # never unpack over an existing folder
  Say ''
  Say "  The setup was opened from inside the zip file. Unpacking it into $dest ..."
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::ExtractToDirectory($zip.FullName, $dest)
  $cmd = Join-Path $dest 'student-setup\install-windows.cmd'
  if (-not ((Test-Path -LiteralPath $cmd) -and (Test-Path -LiteralPath (Join-Path $dest 'student-setup\setup-windows.ps1')))) { Say '  The zip does not hold the setup files.'; exit 1 }
  Say '  Unpacked. Starting the setup from there.'
  Say ''
  Write-Output $cmd
} catch { Say "  Could not unpack the zip by itself: $_"; exit 1 }
