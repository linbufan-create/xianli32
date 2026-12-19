# run_uart_test.ps1 -- build and run the xianli32_uart16550 self-checking test.
# ASCII only. Uses the MSYS2 Verilator binary directly with VERILATOR_ROOT set.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'uart_test'
New-Item -ItemType Directory -Force -Path $build | Out-Null
# Clean build dir every run: avoids stale-object issues on Windows.
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }

$files = @(
  (Join-Path $root 'rtl\xianli32_uart16550.sv'),
  (Join-Path $root 'sim\tb_xianli32_uart16550.sv')
)

Write-Output '== building xianli32_uart16550 test =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_uart16550 --Mdir $obj -o xianli32_uart_smoke.exe --build-jobs 0 @files
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }

Write-Output '== running xianli32_uart16550 test =='
& (Join-Path $obj 'xianli32_uart_smoke.exe')
if ($LASTEXITCODE -ne 0) { Write-Output 'UART TEST FAIL'; exit 1 }
exit 0
