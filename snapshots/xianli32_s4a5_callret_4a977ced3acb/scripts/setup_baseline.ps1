# setup_baseline.ps1 -- populate the isolated S3a-1 work dir from S2-v2 sources
# plus the audited read-only rtl snapshot. Writes only inside this work dir.
$ErrorActionPreference = 'Stop'
$dst = Split-Path -Parent $PSScriptRoot
$src = 'C:\Tools\x86_cpu_from_scratch\build\c190_s2v2_work'
$snap = 'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_s2_v2_930ea9af\rtl'
foreach ($d in @('sim', 'scripts', 'tools')) {
  $target = Join-Path $dst $d
  if (-not (Test-Path -LiteralPath $target)) {
    Copy-Item -Recurse -Path (Join-Path $src $d) -Destination $target
  }
}
if (-not (Test-Path -LiteralPath (Join-Path $dst 'rtl'))) {
  Copy-Item -Recurse -Path (Join-Path $src 'rtl') -Destination (Join-Path $dst 'rtl')
}
Get-ChildItem -Path (Join-Path $snap '*.sv') | ForEach-Object {
  Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $dst 'rtl') -Force
}
Copy-Item -LiteralPath (Join-Path $snap 'SHA256SUMS.txt') -Destination (Join-Path $dst 'rtl\SHA256SUMS.txt') -Force
$bad = 0
$lines = Get-Content -LiteralPath (Join-Path $dst 'rtl\SHA256SUMS.txt') | Where-Object { $_.Trim() }
foreach ($l in $lines) {
  $p = $l -split '\s+'
  $h = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $dst ('rtl\' + $p[1]))).Hash.ToLower()
  if ($h -ne $p[0]) { Write-Output ('MISMATCH ' + $p[1] + ' ' + $h); $bad++ }
}
Write-Output ('rtl_entries=' + $lines.Count + ' bad=' + $bad)
Get-ChildItem -LiteralPath $dst | Select-Object Name, Mode
Write-Output ('tests=' + (Get-ChildItem -LiteralPath (Join-Path $dst 'sim\tests')).Count)
