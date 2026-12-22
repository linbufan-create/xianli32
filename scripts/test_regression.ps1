# test_regression.ps1 -- exercise the scheduler without invoking Verilator.
# A two-way rendezvous detects a serial implementation without timing a speedup.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path -Parent $PSScriptRoot
$testRoot = Join-Path $root ('build\obj_regression_test_' + [guid]::NewGuid().ToString('N'))
$dir = Join-Path $testRoot 'scripts'
New-Item -ItemType Directory -Path $dir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'run_regression.ps1'), (Join-Path $PSScriptRoot '_regression.ps1') -Destination $dir
$runner = Join-Path $dir 'run_regression.ps1'
Set-Content (Join-Path $dir 'lint.ps1') "Write-Output 'LINT PASS'"
$pair = @'
$mine = [IO.Path]::GetFileNameWithoutExtension($PSCommandPath)
$peer = if ($mine -eq 'run_a') { 'run_b' } else { 'run_a' }
Set-Content "$mine.ready" 'ready'
$wait = [Diagnostics.Stopwatch]::StartNew()
while (-not (Test-Path "$peer.ready")) {
  if ($wait.Elapsed.TotalSeconds -gt 15) { exit 2 }
  Start-Sleep -Milliseconds 50
}
Write-Output "$mine PASS"
'@
foreach ($name in 'a', 'b') {
  Set-Content (Join-Path $dir "run_$name.ps1") $pair
}
Set-Content (Join-Path $dir 'run_c.ps1') "Write-Output 'PASS'; exit 7"
Set-Content (Join-Path $dir 'run_d.ps1') "Write-Output 'no marker'; exit 0"
Set-Content (Join-Path $dir 'run_e.ps1') "Write-Output 'last PASS'; exit 0"
Set-Content (Join-Path $dir 'run_f.ps1') "exit 0"

$parallel = & pwsh -NoProfile -File $runner -NamePattern 'run_[ab].ps1' -Jobs 2
if ($LASTEXITCODE -ne 0 -or $parallel[-1] -ne 'REGRESSION PASS') {
  throw "Parallel rendezvous failed: $parallel"
}
foreach ($name in 'a', 'b') {
  $log = Join-Path $testRoot "build\regress_run_$name.log"
  if ((Get-Content -LiteralPath $log) -ne "run_$name PASS") { throw "Bad log $log" }
}
foreach ($jobs in 1, 3) {
  $result = & pwsh -NoProfile -File $runner -NamePattern 'run_[c-f].ps1' -Jobs $jobs
  $rc = $LASTEXITCODE
  $summary = ($result -match '^(PASS|FAIL)\s+rc=') -join ' '
  if ($rc -ne 1 -or $result[-1] -ne 'REGRESSION FAIL: 3 script(s) failed' -or
      $summary -notmatch '^PASS\s+rc=0\s+lint\.ps1 FAIL\s+rc=7\s+run_c\.ps1 FAIL\s+rc=0\s+run_d\.ps1 PASS\s+rc=0\s+run_e\.ps1 FAIL\s+rc=0\s+run_f\.ps1$') {
    throw "Wrong failure propagation, ordering or filter with jobs=$jobs : $result"
  }
}
Write-Output 'SCHEDULER PASS'
exit 0
