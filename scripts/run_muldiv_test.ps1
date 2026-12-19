# run_muldiv_test.ps1 -- build and run the xianli32_muldiv self-checking test.
# ASCII only. Uses the MSYS2 Verilator binary directly with VERILATOR_ROOT set.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
# Use verilator_bin.exe directly: the MSYS2 perl wrapper resolves its root
# as /ucrt64 (not visible to the Windows exe) and fails to find its includes.
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build\muldiv_test'
New-Item -ItemType Directory -Force -Path $build | Out-Null
# Verilator's generated verilated.mk hardcodes `PYTHON3 = python3` and runs
# `python3 .../verilator_includer`. On this machine the first python3 on PATH
# is the WindowsApps alias, which hangs in a non-interactive shell. Put a
# tiny shim directory holding only a copy of the real MSYS2 python3.exe in
# front of PATH: it does not contain g++, so the known-good Strawberry g++
# stays selected while `python3` resolves to a working interpreter.
$shim = Join-Path $build 'bin'
New-Item -ItemType Directory -Force -Path $shim | Out-Null
Copy-Item 'C:\msys64\ucrt64\bin\python3.exe' (Join-Path $shim 'python3.exe') -Force
$env:PATH = $shim + ';' + $env:PATH
# Always rebuild from clean: the Windows Verilator makefile did not detect
# same-second edits to simulation sources and silently reused stale objects.
$obj = Join-Path $build 'obj_dir'
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }

$rtl = Join-Path $root 'rtl\xianli32_muldiv.sv'
$tb  = Join-Path $root 'sim\tb_xianli32_muldiv.sv'

Write-Output '== lint xianli32_muldiv (RTL only, -Wall) =='
& $verilator --lint-only -Wall --top-module xianli32_muldiv $rtl
if ($LASTEXITCODE -ne 0) { Write-Output 'RTL LINT FAIL'; exit 1 }

Write-Output '== building xianli32_muldiv test =='
& $verilator --binary --timing -Wall -Wno-fatal --top-module tb_xianli32_muldiv --Mdir $obj -o xianli32_muldiv_test.exe --build-jobs 2 @($rtl, $tb)
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }

Write-Output '== running xianli32_muldiv test =='
& (Join-Path $obj 'xianli32_muldiv_test.exe')
if ($LASTEXITCODE -ne 0) { Write-Output 'TEST FAIL'; exit 1 }
exit 0
