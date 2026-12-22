# run_regression.ps1 -- lint and run the selected tests in separate pwsh processes.
param(
  [string]$NamePattern = '*',
  [ValidateRange(1, 64)] [int]$Jobs = [Math]::Min(4, [Math]::Max(1, [Environment]::ProcessorCount -shr 1))
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root 'build'
New-Item -ItemType Directory -Force -Path $build | Out-Null
. (Join-Path $PSScriptRoot '_regression.ps1')
$selfName = [System.IO.Path]::GetFileName($PSCommandPath)
$scripts = @()
$scripts += Get-Item (Join-Path $PSScriptRoot 'lint.ps1')
$scripts += Get-ChildItem -Path $PSScriptRoot -File -Filter 'run_*.ps1' |
  Where-Object { $_.Name -ne $selfName -and $_.Name -like $NamePattern } |
  Sort-Object Name

$timer = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("== REGRESSION scripts=$($scripts.Count) jobs=$Jobs ==")
$results = @(Invoke-XianliRegression -Scripts $scripts -LogDir $build -Prefix 'regress_' -Jobs $Jobs)
foreach ($r in $results) {
  Write-Output ('== RUN ' + $r.Script + ' ==')
  $r.Tail | ForEach-Object { Write-Output ('  ' + $_) }
  Write-Output ('  -> {0} (rc={1}, {2:F2}s, log=build/{3})' -f $r.Status, $r.Rc,
    $r.Seconds, [System.IO.Path]::GetFileName($r.Log))
}
Write-Output '== REGRESSION SUMMARY =='
$failed = 0
foreach ($r in $results) {
  Write-Output ('{0,-6} rc={1,-3} {2}' -f $r.Status, $r.Rc, $r.Script)
  if ($r.Status -ne 'PASS') { $failed++ }
}
Write-Output ('Elapsed: {0:F2}s' -f $timer.Elapsed.TotalSeconds)
if ($failed -gt 0) {
  Write-Output ('REGRESSION FAIL: ' + $failed + ' script(s) failed')
  exit 1
}
Write-Output 'REGRESSION PASS'
exit 0
