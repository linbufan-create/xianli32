# run_pic8259_test.ps1 -- lint, build and run the xianli32_pic8259 unit test.
# ASCII only. Uses the MSYS2 Verilator binary directly with VERILATOR_ROOT set.
# Log: build/pic8259_test.log
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
# Use verilator_bin.exe directly: the MSYS2 perl wrapper resolves its root
# as /ucrt64 (not visible to the Windows exe) and fails to find its includes.
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build\pic8259_test'
New-Item -ItemType Directory -Force -Path $build | Out-Null
$log = Join-Path $root 'build\pic8259_test.log'
if (Test-Path $log) { Remove-Item -Force $log }
# Verilator's generated verilated.mk hardcodes `PYTHON3 = python3`; put a copy
# of the real MSYS2 python3.exe in a shim directory in front of PATH so the
# WindowsApps alias is not picked up.
$shim = Join-Path $build 'bin'
New-Item -ItemType Directory -Force -Path $shim | Out-Null
Copy-Item 'C:\msys64\ucrt64\bin\python3.exe' (Join-Path $shim 'python3.exe') -Force
$env:PATH = $shim + ';' + $env:PATH
# Always rebuild from clean: the Windows Verilator makefile did not detect
# same-second edits to simulation sources and silently reused stale objects.
$obj = Join-Path $build 'obj_dir'
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }

$rtl = Join-Path $root 'rtl\xianli32_pic8259.sv'
$tb  = Join-Path $root 'sim\tb_xianli32_pic8259.sv'

Write-Output '== lint xianli32_pic8259 (RTL only, -Wall) ==' | Tee-Object -FilePath $log -Append
$lintOut = & $verilator --lint-only -Wall --top-module xianli32_pic8259 $rtl 2>&1 | ForEach-Object { "$_" }
$lintCode = $LASTEXITCODE
$lintOut | Tee-Object -FilePath $log -Append
if ($lintCode -ne 0 -or ($lintOut -match '%Warning|%Error')) {
  Write-Output 'RTL LINT FAIL' | Tee-Object -FilePath $log -Append
  exit 1
}
Write-Output 'RTL LINT CLEAN (0 warnings, 0 errors)' | Tee-Object -FilePath $log -Append

Write-Output '== building xianli32_pic8259 test ==' | Tee-Object -FilePath $log -Append
$buildOut = & $verilator --binary --timing -Wall -Wno-fatal --top-module tb_xianli32_pic8259 --Mdir $obj -o xianli32_pic8259_test.exe --build-jobs 2 @($rtl, $tb) 2>&1 | ForEach-Object { "$_" }
$buildCode = $LASTEXITCODE
if ($buildCode -ne 0) {
  $buildOut | Tee-Object -FilePath $log -Append
  Write-Output 'BUILD FAIL' | Tee-Object -FilePath $log -Append
  exit 1
}
$tbWarn = @($buildOut | Where-Object { $_ -match '%Warning|%Error' })
if ($tbWarn.Count -gt 0) {
  $tbWarn | Tee-Object -FilePath $log -Append
  Write-Output 'TB BUILD WARNINGS PRESENT' | Tee-Object -FilePath $log -Append
} else {
  Write-Output 'BUILD OK (0 Verilator warnings)' | Tee-Object -FilePath $log -Append
}

Write-Output '== running xianli32_pic8259 test ==' | Tee-Object -FilePath $log -Append
$runOut = & (Join-Path $obj 'xianli32_pic8259_test.exe') 2>&1 | ForEach-Object { "$_" }
$runCode = $LASTEXITCODE
$runOut | Tee-Object -FilePath $log -Append
if ($runCode -ne 0 -or -not ($runOut -match 'RESULT PASS')) {
  Write-Output 'TEST FAIL' | Tee-Object -FilePath $log -Append
  exit 1
}
Write-Output 'PIC8259 TEST PASS' | Tee-Object -FilePath $log -Append
exit 0
