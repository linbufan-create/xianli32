# run_batch1_regression.ps1 -- run verification in a private snapshot copy.
# The copy lives under build/c190_verify_<Tag>/proj and never shares build
# directories with the main checkout. ASCII only.
param(
  [string]$Tag = '',
  [string[]]$Names = @('lint','run_smoke','run_core_smoke','run_m2_selftest',
                       'run_batch1_selftest','run_moffs_selftest',
                       'run_far_flags_test','run_muldiv_test',
                       'run_protected_smoke','run_uart_test','run_ext_irq_test'),
  [ValidateRange(1, 64)] [int]$Jobs = [Math]::Min(4, [Math]::Max(1, [Environment]::ProcessorCount -shr 1))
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
. (Join-Path $PSScriptRoot '_regression.ps1')
$scripts = foreach ($name in $Names) {
  Get-Item -LiteralPath (Join-Path $proj ('scripts\' + $name + '.ps1'))
}
$results = @(Invoke-XianliRegression -Scripts $scripts -LogDir $logs -Jobs $Jobs -StrictLint)
$failed = 0
foreach ($r in $results) {
  if ($r.Status -ne 'PASS') { $failed++ }
  Write-Output ('== ' + [System.IO.Path]::GetFileNameWithoutExtension($r.Script) +
                ' rc=' + $r.Rc + ' ' + $r.Status)
  $r.Tail | ForEach-Object { Write-Output ('  ' + $_) }
}
Write-Output ('REGRESSION_SUMMARY failed=' + $failed + ' total=' + $Names.Count + ' verify=' + $verify)
if ($failed -gt 0) { exit 1 }
Write-Output 'ISOLATED REGRESSION PASS'
exit 0
