# run_s4a3_ring3_preempt.ps1 -- assemble, build and run the S4a3 real-SoC
# ring3 PIT ch0 -> 8259 master IRQ0 -> CPL3 preemption directed test.
# ASCII only. All products stay in this isolated proj/build and the outer
# isolated proj\build and its outer logs directory. S4a5 isolation: portable
# root so the regression runs inside this copy and cannot touch old evidence.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path -Parent $PSScriptRoot
$outroot = Split-Path -Parent $root
$logs = Join-Path $outroot 'logs'
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_s4a3_ring3_preempt'
$rawlog = Join-Path $build 's4a3_ring3_preempt_run.log'
New-Item -ItemType Directory -Force -Path $build | Out-Null
New-Item -ItemType Directory -Force -Path $logs | Out-Null
Set-Content -Path $rawlog -Value '' -Encoding ascii

$nasm = 'C:\Strawberry\c\bin\nasm.exe'
if (-not (Test-Path $nasm)) { $nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source }
if (-not $nasm) { throw 'nasm not found' }
$asm = Join-Path $root 'sim\tests\s4a3_ring3_preempt.asm'
$bin = Join-Path $build 's4a3_ring3_preempt.bin'
$lst = Join-Path $build 's4a3_ring3_preempt.lst'
$hex = Join-Path $build 's4a3_ring3_preempt.hex'
$progWords = 13573
$expBytes = 54290

'== assembling s4a3_ring3_preempt.asm ==' | Tee-Object -FilePath $rawlog -Append
& $nasm -f bin -w+all -l $lst -o $bin $asm 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $rawlog -Append
$rc = $LASTEXITCODE
if ($rc -ne 0) {
  'NASM FAIL' | Tee-Object -FilePath $rawlog -Append
  Copy-Item -Force $rawlog (Join-Path $logs 's4a3_ring3_run.log')
  Write-Output 'S4A3 RING3 PREEMPT TEST FAIL'; exit 1
}
$bytes = [System.IO.File]::ReadAllBytes($bin)
"program binary: $($bytes.Length) bytes" | Tee-Object -FilePath $rawlog -Append
if ($bytes.Length -ne $expBytes) {
  "BAD PROGRAM SIZE: $($bytes.Length) bytes (expected $expBytes)" | Tee-Object -FilePath $rawlog -Append
  Copy-Item -Force $rawlog (Join-Path $logs 's4a3_ring3_run.log')
  Write-Output 'S4A3 RING3 PREEMPT TEST FAIL'; exit 1
}
$lines = New-Object System.Collections.Generic.List[string]
for ($w = 0; $w -lt $progWords; $w++) {
  $b0 = 0; $b1 = 0; $b2 = 0; $b3 = 0
  $i0 = $w * 4
  if ($i0 + 0 -lt $bytes.Length) { $b0 = $bytes[$i0 + 0] }
  if ($i0 + 1 -lt $bytes.Length) { $b1 = $bytes[$i0 + 1] }
  if ($i0 + 2 -lt $bytes.Length) { $b2 = $bytes[$i0 + 2] }
  if ($i0 + 3 -lt $bytes.Length) { $b3 = $bytes[$i0 + 3] }
  $lines.Add(('{0:X2}{1:X2}{2:X2}{3:X2}' -f $b3, $b2, $b1, $b0))
}
[System.IO.File]::WriteAllLines($hex, $lines)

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
  (Join-Path $root 'sim\tb_xianli32_s4a3_ring3_preempt.sv')
)
'== building S4a3 ring3 preemption test ==' | Tee-Object -FilePath $rawlog -Append
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_s4a3_ring3_preempt --Mdir $obj -o xianli32_s4a3_ring3_preempt.exe --build-jobs 2 @files 2>&1 | ForEach-Object { "$_" } | Add-Content -Path $rawlog
$rc = $LASTEXITCODE
if ($rc -ne 0) {
  'BUILD FAIL' | Tee-Object -FilePath $rawlog -Append
  Copy-Item -Force $rawlog (Join-Path $logs 's4a3_ring3_run.log')
  Get-Content -Path $rawlog -Tail 40
  Write-Output 'S4A3 RING3 PREEMPT TEST FAIL'; exit 1
}

'== running S4a3 ring3 preemption test ==' | Tee-Object -FilePath $rawlog -Append
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_s4a3_ring3_preempt.exe') 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $rawlog -Append
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
Copy-Item -Force $rawlog (Join-Path $logs 's4a3_ring3_run.log')
if ($rc -ne 0) {
  'S4A3 RING3 PREEMPT TEST FAIL' | Tee-Object -FilePath $rawlog -Append
  Write-Output 'S4A3 RING3 PREEMPT TEST FAIL'; exit 1
}
if (-not (Select-String -Path $rawlog -SimpleMatch 'RESULT PASS' -Quiet)) {
  'RESULT PASS line missing from log' | Tee-Object -FilePath $rawlog -Append
  Write-Output 'S4A3 RING3 PREEMPT TEST FAIL'; exit 1
}
if (Select-String -Path $rawlog -SimpleMatch 'RESULT FAIL' -Quiet) {
  'RESULT FAIL line present in log' | Tee-Object -FilePath $rawlog -Append
  Write-Output 'S4A3 RING3 PREEMPT TEST FAIL'; exit 1
}
Write-Output 'S4A3 RING3 PREEMPT TEST PASS'
