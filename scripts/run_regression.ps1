# run_regression.ps1 -- run lint plus every run_*.ps1 regression script.
# Each script runs in its own pwsh process so its "exit N" cannot end the sweep.
# Logs are saved under build/regress_<name>.log. ASCII only.
param(
  [string]$NamePattern = '*'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root 'build'
New-Item -ItemType Directory -Force -Path $build | Out-Null
$selfName = [System.IO.Path]::GetFileName($PSCommandPath)
$scripts = @()
$scripts += Get-Item (Join-Path $PSScriptRoot 'lint.ps1')
$scripts += Get-ChildItem -Path $PSScriptRoot -Filter 'run_*.ps1' |
  Where-Object { $_.Name -ne $selfName -and $_.Name -like $NamePattern } |
  Sort-Object Name
$results = @()
foreach ($s in $scripts) {
  $log = Join-Path $build ('regress_' + $s.BaseName + '.log')
  Write-Output ('== RUN ' + $s.Name + ' ==')
  $out = & pwsh -NoProfile -File $s.FullName 2>&1
  $rc = $LASTEXITCODE
  $text = ($out | ForEach-Object { $_.ToString() })
  [System.IO.File]::WriteAllLines($log, [string[]]$text)
  $tail = $text | Select-Object -Last 6
  $tail | ForEach-Object { Write-Output ('  ' + $_) }
  $ok = ($rc -eq 0) -and (($text -join "`n") -match '(?i)\bPASS\b|LINT PASS')
  $status = if ($ok) { 'PASS' } else { 'FAIL' }
  $results += [pscustomobject]@{ Script = $s.Name; Rc = $rc; Status = $status; Log = ('build/' + $s.BaseName + '_' + 'regress.log') }
  Write-Output ('  -> ' + $status + ' (rc=' + $rc + ', log=build/regress_' + $s.BaseName + '.log)')
}
Write-Output '== REGRESSION SUMMARY =='
$failed = 0
foreach ($r in $results) {
  Write-Output ('{0,-6} rc={1,-3} {2}' -f $r.Status, $r.Rc, $r.Script)
  if ($r.Status -ne 'PASS') { $failed++ }
}
if ($failed -gt 0) {
  Write-Output ('REGRESSION FAIL: ' + $failed + ' script(s) failed')
  exit 1
}
Write-Output 'REGRESSION PASS'
exit 0
