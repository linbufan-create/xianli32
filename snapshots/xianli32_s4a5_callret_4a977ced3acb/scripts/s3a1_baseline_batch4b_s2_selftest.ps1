# s3a1_baseline_batch4b_s2_selftest.ps1 -- comparative control only:
# run the UNMODIFIED frozen S2 batch4b_s2 TB + asm against the SIGNED-OFF
# S2-v2 snapshot RTL (walk-only baseline, no TLB) in an isolated obj dir.
# Outputs go under logs_s3a1\baseline_*.log. Does not touch snapshots.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$base = Join-Path $root 'logs_s3a1'
$obj = Join-Path $root 'build\obj_s3a1_base_batch4b_s2'
$exe = Join-Path $obj 'xianli32_batch4b_s2_base.exe'
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
New-Item -ItemType Directory -Force -Path $base | Out-Null
$snap = 'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_s2_v2_930ea9af\rtl'
if (-not (Test-Path $exe)) {
  if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
  $names = @('xianli32_pkg.sv','xianli32_dec_pkg.sv','xianli32_alu.sv','xianli32_decoder.sv','xianli32_mem.sv','xianli32_muldiv.sv','xianli32_mmu.sv','xianli32_core.sv')
  $files = @(); foreach ($n in $names) { $files += (Join-Path $snap $n) }
  $files += (Join-Path $root 'sim\tb_xianli32_batch4b_s2.sv')
  & $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --top-module tb_xianli32_batch4b_s2 --Mdir $obj -o xianli32_batch4b_s2_base.exe --build-jobs 0 @files 2>&1 | Out-File -Encoding ascii (Join-Path $base 'baseline_batch4b_s2_build.log')
  if ($LASTEXITCODE -ne 0) { Write-Output 'BASELINE BUILD FAIL'; exit 1 }
}
$hex = Join-Path $root 'build\s2_main.hex'
& $exe ('+HEX=' + $hex) '+TEST=s2_main' '+MAXC=60000000' 2>&1 | ForEach-Object { $_.ToString() } | Out-File -Encoding ascii (Join-Path $base 'baseline_s2v2_rtl_batch4b_s2_orig_tb.log')
$rc = $LASTEXITCODE
Write-Output ('baseline snapshot RTL + original s2 TB rc=' + $rc)
Get-Content (Join-Path $base 'baseline_s2v2_rtl_batch4b_s2_orig_tb.log') | Select-Object -Last 6
exit $rc
