$ErrorActionPreference = 'Stop'
$snapRoot = 'C:\Tools\x86_cpu_from_scratch\snapshots'
$s4a = Join-Path $snapRoot 'xianli32_batch4a_62d83e2f'
$scmp = Join-Path $snapRoot 'xianli32_cmp8_e9f38ba5'
$sfin = Join-Path $snapRoot 'xianli32_final_251c67c5'

function Get-SnapshotHashes([string]$root) {
  $map = @{}
  foreach ($line in Get-Content (Join-Path $root 'SHA256SUMS')) {
    if ($line -match '^([0-9A-Fa-f]{64})\s+(.*)$') {
      $map[$Matches[2].Trim()] = $Matches[1].ToUpperInvariant()
    }
  }
  return $map
}
function Get-TreeHashes([string]$root, [string[]]$dirs) {
  $map = @{}
  foreach ($d in $dirs) {
    $base = Join-Path $root $d
    if (-not (Test-Path -LiteralPath $base)) { continue }
    Get-ChildItem -Recurse -File $base | ForEach-Object {
      $rel = $_.FullName.Substring($root.Length + 1).Replace('\', '/')
      $map[$rel] = (Get-FileHash -Algorithm SHA256 $_.FullName).Hash.ToUpperInvariant()
    }
  }
  return $map
}
function Verify-Snapshot([string]$name, [string]$root, $sums) {
  $bad = 0
  $missing = 0
  foreach ($rel in $sums.Keys) {
    $p = Join-Path $root $rel
    if (-not (Test-Path -LiteralPath $p)) { $missing++; Write-Output "MISSING $name $rel"; continue }
    $h = (Get-FileHash -Algorithm SHA256 $p).Hash.ToUpperInvariant()
    if ($h -ne $sums[$rel]) { $bad++; Write-Output "BAD $name $rel got=$h exp=$($sums[$rel])" }
  }
  Write-Output "SNAPSHOT $name listed=$($sums.Count) bad=$bad missing=$missing"
}
$sums4a = Get-SnapshotHashes $s4a
$sumscmp = Get-SnapshotHashes $scmp
$sumsfin = Get-SnapshotHashes $sfin
$sumsfinRtl = @{}
foreach ($k in $sumsfin.Keys) { $sumsfinRtl['rtl/' + $k] = $sumsfin[$k] }
Verify-Snapshot 'batch4a' $s4a $sums4a
Verify-Snapshot 'cmp8' $scmp $sumscmp
Verify-Snapshot 'final' $sfin $sumsfinRtl
$dirs = @('rtl', 'sim', 'scripts')
$h4a = Get-TreeHashes $s4a $dirs
$hcmp = Get-TreeHashes $scmp $dirs
$hfin = Get-TreeHashes $sfin $dirs
$all = @($h4a.Keys) + @($hcmp.Keys) + @($hfin.Keys) | Sort-Object -Unique
Write-Output '=== RTL/SIM/SCRIPTS PRESENCE/DIFF (vs final) ==='
foreach ($rel in $all) {
  $f = if ($hfin.ContainsKey($rel)) { $hfin[$rel] } else { 'ABSENT' }
  $a = if ($h4a.ContainsKey($rel)) { $h4a[$rel] } else { 'ABSENT' }
  $c = if ($hcmp.ContainsKey($rel)) { $hcmp[$rel] } else { 'ABSENT' }
  if (($a -ne $f) -or ($c -ne $f)) {
    $fa = if ($a -eq $f) { 'same' } elseif ($a -eq 'ABSENT') { 'absent' } else { 'CHANGED' }
    $fc = if ($c -eq $f) { 'same' } elseif ($c -eq 'ABSENT') { 'absent' } else { 'CHANGED' }
    $ac = if ($a -eq $c) { 'EQUAL' } else { 'DIFF' }
    Write-Output ("{0}  vsFinal: 4a={1} cmp8={2}  4aVsCmp8={3}" -f $rel, $fa, $fc, $ac)
  }
}
Write-Output '=== HASHES OF CHANGED/NEW FILES ==='
foreach ($rel in $all) {
  $f = if ($hfin.ContainsKey($rel)) { $hfin[$rel] } else { 'ABSENT' }
  $a = if ($h4a.ContainsKey($rel)) { $h4a[$rel] } else { 'ABSENT' }
  $c = if ($hcmp.ContainsKey($rel)) { $hcmp[$rel] } else { 'ABSENT' }
  if (($a -ne $f) -or ($c -ne $f)) {
    Write-Output ("{0}`n  final={1}`n  4a   ={2}`n  cmp8 ={3}" -f $rel, $f, $a, $c)
  }
}
Write-Output '=== 4A TOP-LEVEL NON rtl/sim/scripts ==='
Get-ChildItem -Force $s4a | Where-Object { $_.Name -notin @('rtl', 'sim', 'scripts', 'logs') } | ForEach-Object { Write-Output $_.Name }
