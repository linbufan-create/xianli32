# run_batch1_regression.ps1 -- run verification in a private snapshot copy.
# The copy lives under build/c190_verify_<Tag>/proj and never shares build
# directories with the main checkout. ASCII only.
param(
  [string]$Tag = '',
  [string[]]$Names = @('lint','run_smoke','run_core_smoke','run_m2_selftest',
                       'run_batch1_selftest','run_moffs_selftest',
                       'run_far_flags_test','run_muldiv_test',
                       'run_protected_smoke','run_uart_test','run_ext_irq_test')
)
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Tag)) {
  $Tag = 'run_' + [DateTime]::Now.ToString('yyyyMMdd_HHmmss_fff') + '_' + $PID
}
$root = Split-Path -Parent $PSScriptRoot
$verify = Join-Path $root ('build\c190_verify_' + $Tag)
$proj = Join-Path $verify 'proj'
$logs = Join-Path $verify 'logs'
if (Test-Path $verify) { Write-Output ('verify tag already exists: ' + $verify); exit 2 }
New-Item -ItemType Directory -Force -Path $proj, $logs | Out-Null
Copy-Item -Recurse (Join-Path $root 'rtl') (Join-Path $proj 'rtl')
Copy-Item -Recurse (Join-Path $root 'sim') (Join-Path $proj 'sim')
Copy-Item -Recurse (Join-Path $root 'scripts') (Join-Path $proj 'scripts')
$failed = 0
foreach ($name in $Names) {
  $script = Join-Path $proj ('scripts\' + $name + '.ps1')
  $log = Join-Path $logs ($name + '.log')
  $out = & pwsh -NoProfile -File $script 2>&1
  $rc = $LASTEXITCODE
  $text = @($out | ForEach-Object { $_.ToString() })
  [System.IO.File]::WriteAllLines($log, [string[]]$text)
  $tail = $text | Select-Object -Last 8
  $joined = ($text -join "`n")
  $ok = ($rc -eq 0) -and ($joined -match '(?i)\bPASS\b')
  if ($name -eq 'lint') { $ok = ($rc -eq 0) -and ($joined -match 'LINT PASS') }
  if (-not $ok) { $failed++ }
  Write-Output ('== ' + $name + ' rc=' + $rc + ' ' + $(if ($ok) { 'PASS' } else { 'FAIL' }))
  $tail | ForEach-Object { Write-Output ('  ' + $_) }
}
Write-Output ('REGRESSION_SUMMARY failed=' + $failed + ' total=' + $Names.Count + ' verify=' + $verify)
if ($failed -gt 0) { exit 1 }
Write-Output 'ISOLATED REGRESSION PASS'
exit 0
