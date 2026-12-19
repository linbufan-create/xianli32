# run_soc_smoke.ps1 -- build and run the M0/M1 xianli32_soc wiring smoke.
# ASCII only. Uses the MSYS2 Verilator binary directly with VERILATOR_ROOT set.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_soc'
New-Item -ItemType Directory -Force -Path $build | Out-Null
# Clean rebuild avoids the Windows incremental make stale-object issue.
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }

$files = @(
  (Join-Path $root 'rtl\xianli32_pkg.sv'),
  (Join-Path $root 'rtl\xianli32_dec_pkg.sv'),
  (Join-Path $root 'rtl\xianli32_alu.sv'),
  (Join-Path $root 'rtl\xianli32_decoder.sv'),
  (Join-Path $root 'rtl\xianli32_mem.sv'),
  (Join-Path $root 'rtl\xianli32_muldiv.sv'),
  (Join-Path $root 'rtl\xianli32_mmu.sv'),
  (Join-Path $root 'rtl\xianli32_tlb.sv'),
  (Join-Path $root 'rtl\xianli32_core.sv'),
  (Join-Path $root 'rtl\xianli32_bringup_ram.sv'),
  (Join-Path $root 'rtl\xianli32_uart16550.sv'),
  (Join-Path $root 'rtl\xianli32_boot_rom.sv'),
  (Join-Path $root 'rtl\xianli32_pic8259.sv'),
  (Join-Path $root 'rtl\xianli32_pit8254.sv'),
  (Join-Path $root 'rtl\xianli32_soc.sv'),
  (Join-Path $root 'sim\tb_xianli32_soc_smoke.sv')
)

Write-Output '== building xianli32_soc smoke =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_soc_smoke --Mdir $obj -o xianli32_soc_smoke.exe --build-jobs 2 @files
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }

Write-Output '== running xianli32_soc smoke =='
& (Join-Path $obj 'xianli32_soc_smoke.exe')
if ($LASTEXITCODE -ne 0) { Write-Output 'SMOKE FAIL'; exit 1 }
exit 0
