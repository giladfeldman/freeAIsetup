# Runs the Docker tests for the setup scripts. Needs Docker Desktop running (Linux containers).
#   powershell -ExecutionPolicy Bypass -File tests\run-tests.ps1            # both tests
#   powershell -ExecutionPolicy Bypass -File tests\run-tests.ps1 -Only stub # quick Mac-branch test only
param([ValidateSet('all','stub','intel','full','exits','uninstall','switch','articles','vibe','consult')][string]$Only = 'all')
$src = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
docker build --label vibe.project=freeAIsetup -t metascience-setup-test (Join-Path $src 'tests')
if ($LASTEXITCODE -ne 0) { Write-Host 'FAIL docker build'; exit 1 }
$failed = @()   # a test that fails must fail this script too (its exit code), not only print RESULT ... fail=N
if ($Only -in 'all','stub') { docker run --rm --label vibe.project=freeAIsetup --label vibe.ephemeral=true -v "${src}:/src:ro" metascience-setup-test bash /src/tests/mac-stub.sh; if ($LASTEXITCODE -ne 0) { $failed += 'mac-stub' } }
if ($Only -in 'all','intel') { docker run --rm --label vibe.project=freeAIsetup --label vibe.ephemeral=true -v "${src}:/src:ro" metascience-setup-test bash /src/tests/mac-stub-intel.sh; if ($LASTEXITCODE -ne 0) { $failed += 'mac-stub-intel' } }
if ($Only -in 'all','exits') { docker run --rm --label vibe.project=freeAIsetup --label vibe.ephemeral=true -v "${src}:/src:ro" metascience-setup-test bash /src/tests/exit-paths.sh; if ($LASTEXITCODE -ne 0) { $failed += 'exit-paths' } }
if ($Only -in 'all','uninstall') { docker run --rm --label vibe.project=freeAIsetup --label vibe.ephemeral=true -v "${src}:/src:ro" metascience-setup-test bash /src/tests/uninstall.sh; if ($LASTEXITCODE -ne 0) { $failed += 'uninstall' } }
if ($Only -in 'all','full') { docker run --rm --label vibe.project=freeAIsetup --label vibe.ephemeral=true -v "${src}:/src:ro" metascience-setup-test bash /src/tests/linux-full.sh; if ($LASTEXITCODE -ne 0) { $failed += 'linux-full' } }
if ($Only -eq 'switch') { docker run --rm --label vibe.project=freeAIsetup --label vibe.ephemeral=true -v "${src}:/src:ro" metascience-setup-test bash /src/tests/linux-switch.sh; if ($LASTEXITCODE -ne 0) { $failed += 'linux-switch' } }   # QA 3b on Linux, not in 'all' (downloads OpenCode), d-a907cb
if ($Only -eq 'vibe') { docker run --rm --label vibe.project=freeAIsetup --label vibe.ephemeral=true -v "${src}:/src:ro" metascience-setup-test bash /src/tests/vibe-real.sh; if ($LASTEXITCODE -ne 0) { $failed += 'vibe-real' } }   # Mistral Vibe installed and removed for real
# article-finder under student conditions (OpenCode free model, no sign-in), not in 'all' (downloads it and uses the
# free model's daily limit). $env:AF_TEST_EMAIL = a real contact address for the article services (passed at run time,
# never stored); the AI answers land in tmp\af-out
if ($Only -in 'articles', 'consult') {   # consult: only the consult requests (saves the free model's daily limit)
  $out = Join-Path $src 'tmp\af-out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
  docker run --rm --label vibe.project=freeAIsetup --label vibe.ephemeral=true -e AF_TEST_EMAIL -e "SKILL_TEST_ONLY=$Only" -v "${src}:/src:ro" -v "${out}:/out" metascience-setup-test bash /src/tests/article-finder.sh
  if ($LASTEXITCODE -ne 0) { $failed += 'article-finder' }
}
if ($failed) { Write-Host "FAILED: $($failed -join ', ')"; exit 1 }
exit 0
