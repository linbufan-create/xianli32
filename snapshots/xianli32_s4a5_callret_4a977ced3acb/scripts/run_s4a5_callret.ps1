# run_s4a5_callret.ps1 -- assemble, build and run S4a5 real-SoC CALL/RET
# directed suite. ASCII only. All products stay in this isolated proj/build
# and the outer build\c190_s4a5_callret\logs directory.
param([string]$SimArgs = '')
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = 'C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\proj'
$outroot = 'C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret'
$logs = Join-Path $outroot 'logs'
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_s4a5_callret'
$rawlog = Join-Path $build 's4a5_callret_run.log'
New-Item -ItemType Directory -Force -Path $build | Out-Null
New-Item -ItemType Directory -Force -Path $logs | Out-Null
Set-Content -Path $rawlog -Value '' -Encoding ascii

'== assembling s4a5_callret.asm ==' | Tee-Object -FilePath $rawlog -Append
& python (Join-Path $root 'tools_s4a5\build_image.py') 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $rawlog -Append
if ($LASTEXITCODE -ne 0) {
  'NASM/BUILD_IMAGE FAIL' | Tee-Object -FilePath $rawlog -Append
  Copy-Item -Force $rawlog (Join-Path $logs 's4a5_callret_directed.log')
  Write-Output 'S4A5 CALL/RET TEST FAIL'; exit 1
}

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
  (Join-Path $root 'sim\tb_xianli32_s4a5_callret.sv')
)
$incdir = '+incdir+' + (Join-Path $root 'sim')
'== building S4a5 CALL/RET test ==' | Tee-Object -FilePath $rawlog -Append
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_s4a5_callret --Mdir $obj -o xianli32_s4a5_callret.exe --build-jobs 2 $incdir @files 2>&1 | ForEach-Object { "$_" } | Add-Content -Path $rawlog
if ($LASTEXITCODE -ne 0) {
  'BUILD FAIL' | Tee-Object -FilePath $rawlog -Append
  Copy-Item -Force $rawlog (Join-Path $logs 's4a5_callret_directed.log')
  Get-Content -Path $rawlog -Tail 80
  Write-Output 'S4A5 CALL/RET TEST FAIL'; exit 1
}

$simArgList = @()
if ($SimArgs.Trim().Length -gt 0) { $simArgList = $SimArgs.Trim() -split '\s+' }
'== running S4a5 CALL/RET test ==' | Tee-Object -FilePath $rawlog -Append
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_s4a5_callret.exe') @simArgList 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $rawlog -Append
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
$logName = 's4a5_callret_directed.log'
if ($SimArgs.Trim().Length -gt 0) { $logName = 's4a5_callret_tuning.log' }
Copy-Item -Force $rawlog (Join-Path $logs $logName)
if ($rc -ne 0) {
  'S4A5 CALL/RET TEST FAIL' | Tee-Object -FilePath $rawlog -Append
  Copy-Item -Force $rawlog (Join-Path $logs $logName)
  Write-Output 'S4A5 CALL/RET TEST FAIL'; exit 1
}
if ($SimArgs.Trim().Length -eq 0) {
  if (-not (Select-String -Path $rawlog -SimpleMatch 'RESULT PASS' -Quiet)) {
    'RESULT PASS line missing from log' | Tee-Object -FilePath $rawlog -Append
    Copy-Item -Force $rawlog (Join-Path $logs $logName)
    Write-Output 'S4A5 CALL/RET TEST FAIL'; exit 1
  }
  if (Select-String -Path $rawlog -SimpleMatch 'RESULT FAIL' -Quiet) {
    'RESULT FAIL line present in log' | Tee-Object -FilePath $rawlog -Append
    Copy-Item -Force $rawlog (Join-Path $logs $logName)
    Write-Output 'S4A5 CALL/RET TEST FAIL'; exit 1
  }
  Write-Output 'S4A5 CALL/RET TEST PASS'
} else {
  Write-Output 'S4A5 tuning run complete'
}
