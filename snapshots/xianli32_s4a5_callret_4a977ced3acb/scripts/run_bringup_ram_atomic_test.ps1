# run_bringup_ram_atomic_test.ps1 -- unit test for the atomic 64-bit
# (size=2'b11) contract of xianli32_bringup_ram in the private
# c190_cmp8_fix project copy.
# Outputs: build/obj_ram_atomic.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_ram_atomic'
New-Item -ItemType Directory -Force -Path $build | Out-Null

if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
$files = @(
  (Join-Path $root 'rtl\xianli32_pkg.sv'),
  (Join-Path $root 'rtl\xianli32_bringup_ram.sv'),
  (Join-Path $root 'sim\tb_xianli32_bringup_ram_atomic.sv')
)
Write-Output '== building xianli32_bringup_ram atomic test =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-TIMESCALEMOD --top-module tb_xianli32_bringup_ram_atomic --Mdir $obj -o xianli32_bringup_ram_atomic.exe --build-jobs 2 @files
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
Write-Output '== running xianli32_bringup_ram atomic test =='
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_bringup_ram_atomic.exe') @args
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) { Write-Output 'BRINGUP RAM ATOMIC TEST FAIL'; exit 1 }
Write-Output 'BRINGUP RAM ATOMIC TEST PASS'
exit 0
