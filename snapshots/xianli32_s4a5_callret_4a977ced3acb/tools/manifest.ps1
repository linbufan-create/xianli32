$ErrorActionPreference = 'Stop'
$snap = 'C:\Tools\x86_cpu_from_scratch\snapshots'
$s4a = Join-Path $snap 'xianli32_batch4a_62d83e2f'
$scmp = Join-Path $snap 'xianli32_cmp8_e9f38ba5'
$root = 'C:\Tools\x86_cpu_from_scratch\build\c190_merged_4a_cmp8'
$proj = Join-Path $root 'proj'
$logs = Join-Path $root 'logs'
New-Item -ItemType Directory -Force -Path $logs | Out-Null

$cmp8Set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($r in @(
  'rtl\xianli32_pkg.sv', 'rtl\xianli32_mem.sv', 'rtl\xianli32_bringup_ram.sv',
  'sim\tb_xianli32_batch2_selftest.sv', 'sim\tb_xianli32_cmp8_atomic.sv', 'sim\tb_xianli32_bringup_ram_atomic.sv',
  'sim\tests\cmp8_atomic.asm',
  'scripts\run_cmp8_atomic_test.ps1', 'scripts\run_bringup_ram_atomic_test.ps1', 'scripts\run_regression.ps1',
  'hotfix1_snapshot\hotfix_width_selftest.asm', 'hotfix1_snapshot\tb_xianli32_hotfix.sv'
)) { [void]$cmp8Set.Add($r) }

function Sha256([string]$path) {
  return (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
}

$files = Get-ChildItem -LiteralPath $proj -Recurse -File | Where-Object {
  $rel = $_.FullName.Substring($proj.Length + 1)
  return -not ($rel -like 'build\*' -or $rel -eq 'build')
} | Sort-Object FullName

$tsv = @("relative_path`torigin`tsha256`tsource_hash_match")
$md = @('| File | Origin | SHA256 | Source hash match |', '| --- | --- | --- | --- |')
$counts = @{}
$mismatch = 0
foreach ($f in $files) {
  $rel = $f.FullName.Substring($proj.Length + 1)
  $h = Sha256 $f.FullName
  if ($rel -eq 'rtl\xianli32_core.sv') {
    $origin = 'merged (git merge-file base=final ours=4A theirs=cmp8 + acc1 readonly target fix)'
    $match = 'n/a (merged artifact; pre-fix FA33A420, post-fix FFEB6DAF)'
  } elseif ($cmp8Set.Contains($rel)) {
    $origin = 'cmp8 snapshot'
    $src = Join-Path $scmp $rel
    if ((Test-Path -LiteralPath $src) -and ((Sha256 $src) -eq $h)) { $match = 'YES' } else { $match = 'NO'; $mismatch++ }
  } else {
    $origin = '4A snapshot'
    $src = Join-Path $s4a $rel
    if ((Test-Path -LiteralPath $src) -and ((Sha256 $src) -eq $h)) { $match = 'YES' } else { $match = 'NO'; $mismatch++ }
  }
  if (-not $counts.ContainsKey($origin)) { $counts[$origin] = 0 }
  $counts[$origin]++
  $tsv += ("{0}`t{1}`t{2}`t{3}" -f $rel, $origin, $h, $match)
  $md += ("| {0} | {1} | {2} | {3} |" -f ($rel -replace '\\', '/'), $origin, $h, $match)
}
$tsv | Set-Content -Encoding utf8NoBOM (Join-Path $logs 'proj_manifest.tsv')
$md | Set-Content -Encoding utf8NoBOM (Join-Path $root 'tools\manifest_table.md')
Write-Output "TOTAL_FILES=$($files.Count) MISMATCH=$mismatch"
foreach ($k in $counts.Keys) { Write-Output ("ORIGIN $k = $($counts[$k])") }
foreach ($r in @('rtl\xianli32_core.sv','rtl\xianli32_pkg.sv','rtl\xianli32_mem.sv','rtl\xianli32_bringup_ram.sv','sim\tb_xianli32_batch2_selftest.sv','sim\tb_xianli32_cmp8_atomic.sv','sim\tb_xianli32_bringup_ram_atomic.sv','sim\tests\cmp8_atomic.asm','scripts\run_cmp8_atomic_test.ps1','scripts\run_bringup_ram_atomic_test.ps1','scripts\run_regression.ps1','scripts\run_batch4a_selftest.ps1','scripts\run_batch1_regression.ps1','sim\tb_xianli32_batch4a.sv','sim\tests\batch4a_ring3.asm','sim\tests\batch4a_tss.asm')) {
  $p = Join-Path $proj $r
  if (Test-Path -LiteralPath $p) { Write-Output ("{0}  {1}" -f (Sha256 $p), $r) } else { Write-Output ("ABSENT  $r") }
}
