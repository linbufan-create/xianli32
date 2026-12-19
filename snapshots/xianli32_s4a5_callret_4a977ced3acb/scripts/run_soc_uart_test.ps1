# run_soc_uart_test.ps1 -- assemble, build and run the end-to-end SoC COM1
# UART marker test. ASCII only.
#   sim/tests/soc_uart_hello.asm -> build/soc_uart_hello.bin/hex
#   real xianli32_core + xianli32_soc(+16550) + tb_xianli32_soc_uart
# Full build/run transcript is kept in build/soc_uart_run.log.
# Requires NASM (PATH, else Strawberry Perl's nasm) and MSYS2 Verilator.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_soc_uart'
$log = Join-Path $build 'soc_uart_run.log'
New-Item -ItemType Directory -Force -Path $build | Out-Null
# Start a fresh log for each run so repeated runs are easy to compare.
Set-Content -Path $log -Value '' -Encoding ascii

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$asm = Join-Path $root 'sim\tests\soc_uart_hello.asm'
$bin = Join-Path $build 'soc_uart_hello.bin'
$hex = Join-Path $build 'soc_uart_hello.hex'

"== assembling $asm ==" | Tee-Object -FilePath $log -Append
& $nasm -f bin -o $bin $asm 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log -Append
$rc = $LASTEXITCODE
if ($rc -ne 0) {
  'NASM FAIL' | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART TEST FAIL'; exit 1
}

# Convert the flat binary to a 1024-word (4 KiB) little-endian hex image
# consumed by tb_xianli32_soc_uart.sv via $readmemh.
$bytes = [System.IO.File]::ReadAllBytes($bin)
"program binary: $($bytes.Length) bytes" | Tee-Object -FilePath $log -Append
if (($bytes.Length -lt 1) -or ($bytes.Length -gt 4096)) {
  "BAD PROGRAM SIZE: $($bytes.Length) bytes (expected 1..4096)" | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART TEST FAIL'; exit 1
}
$lines = New-Object System.Collections.Generic.List[string]
for ($w = 0; $w -lt 1024; $w++) {
  $b0 = 0; $b1 = 0; $b2 = 0; $b3 = 0
  $i0 = $w * 4
  if ($i0 + 0 -lt $bytes.Length) { $b0 = $bytes[$i0 + 0] }
  if ($i0 + 1 -lt $bytes.Length) { $b1 = $bytes[$i0 + 1] }
  if ($i0 + 2 -lt $bytes.Length) { $b2 = $bytes[$i0 + 2] }
  if ($i0 + 3 -lt $bytes.Length) { $b3 = $bytes[$i0 + 3] }
  $lines.Add(('{0:X2}{1:X2}{2:X2}{3:X2}' -f $b3, $b2, $b1, $b0))
}
[System.IO.File]::WriteAllLines($hex, $lines)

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
  (Join-Path $root 'sim\tb_xianli32_soc_uart.sv')
)
'== building xianli32_soc UART test ==' | Tee-Object -FilePath $log -Append
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_soc_uart --Mdir $obj -o xianli32_soc_uart.exe --build-jobs 2 @files 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log -Append
$rc = $LASTEXITCODE
if ($rc -ne 0) {
  'BUILD FAIL' | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART TEST FAIL'; exit 1
}

'== running xianli32_soc UART test ==' | Tee-Object -FilePath $log -Append
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_soc_uart.exe') 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log -Append
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) {
  'SOC UART TEST FAIL' | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART TEST FAIL'; exit 1
}
if (-not (Select-String -Path $log -SimpleMatch 'RESULT PASS' -Quiet)) {
  'RESULT PASS line missing from log' | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART TEST FAIL'; exit 1
}
exit 0
