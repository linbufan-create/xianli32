$ErrorActionPreference = 'Stop'
$snap = 'C:\Tools\x86_cpu_from_scratch\snapshots'
$s4a = Join-Path $snap 'xianli32_batch4a_62d83e2f'
$scmp = Join-Path $snap 'xianli32_cmp8_e9f38ba5'
$sfin = Join-Path $snap 'xianli32_final_251c67c5'
$root = 'C:\Tools\x86_cpu_from_scratch\build\c190_merged_4a_cmp8'
$proj = Join-Path $root 'proj'
$tools = Join-Path $root 'tools'
if (Test-Path -LiteralPath $proj) { throw "proj already exists: $proj" }

New-Item -ItemType Directory -Force -Path $proj | Out-Null
Copy-Item -Recurse (Join-Path $s4a 'rtl') (Join-Path $proj 'rtl')
Copy-Item -Recurse (Join-Path $s4a 'sim') (Join-Path $proj 'sim')
Copy-Item -Recurse (Join-Path $s4a 'scripts') (Join-Path $proj 'scripts')

# RTL: pkg/mem/bringup_ram are untouched by 4A, take cmp8 snapshot versions.
foreach ($f in 'xianli32_pkg.sv', 'xianli32_mem.sv', 'xianli32_bringup_ram.sv') {
  Copy-Item (Join-Path $scmp "rtl\$f") (Join-Path $proj "rtl\$f") -Force
}
# core: keep 4A snapshot bytes untouched until merge is validated.
Copy-Item (Join-Path $proj 'rtl\xianli32_core.sv') (Join-Path $tools 'core_4a_snapshot.sv') -Force

# Tests from cmp8 snapshot only (never touch 4A tbs/asms/expectations).
foreach ($f in 'tb_xianli32_batch2_selftest.sv', 'tb_xianli32_cmp8_atomic.sv', 'tb_xianli32_bringup_ram_atomic.sv') {
  Copy-Item (Join-Path $scmp "sim\$f") (Join-Path $proj "sim\$f") -Force
}
Copy-Item (Join-Path $scmp 'sim\tests\cmp8_atomic.asm') (Join-Path $proj 'sim\tests\cmp8_atomic.asm') -Force
foreach ($f in 'run_cmp8_atomic_test.ps1', 'run_bringup_ram_atomic_test.ps1', 'run_regression.ps1') {
  Copy-Item (Join-Path $scmp "scripts\$f") (Join-Path $proj "scripts\$f") -Force
}
Copy-Item -Recurse (Join-Path $scmp 'hotfix1_snapshot') (Join-Path $proj 'hotfix1_snapshot')

# Working copy for three-way merge.
Copy-Item (Join-Path $proj 'rtl\xianli32_core.sv') (Join-Path $tools 'core_merge_work.sv') -Force

Write-Output 'STAGED OK'
Get-ChildItem $proj | Select-Object Name, Mode | Format-Table -AutoSize
