# run_soc_uart_bootrom_test.ps1 -- optional on-chip boot ROM self-test.
# ASCII only.
# Steps:
#   1. assemble sim/tests/soc_uart_hello.asm with -DBOOTROM into a 64 KiB
#      ROM image (build/soc_bootrom.bin);
#   2. cross-check every non-NOP 16-byte line against the 128-bit constants
#      embedded in rtl/xianli32_boot_rom.sv (default lines are NOP fill);
#   3. build and run tb_xianli32_soc_bootrom: xianli32_soc with
#      BOOT_ROM_ENABLE=1, zero memory preload, core boots at FFFFFFF0 and
#      the testbench decodes the marker from uart_txd_o with 8N1 timing.
# Transcript: build/soc_uart_bootrom_run.log.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_soc_bootrom'
$log = Join-Path $build 'soc_uart_bootrom_run.log'
New-Item -ItemType Directory -Force -Path $build | Out-Null
Set-Content -Path $log -Value '' -Encoding ascii

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$asm = Join-Path $root 'sim\tests\soc_uart_hello.asm'
$bin = Join-Path $build 'soc_bootrom.bin'
$romRtl = Join-Path $root 'rtl\xianli32_boot_rom.sv'

"== assembling boot ROM image (NASM -DBOOTROM) ==" | Tee-Object -FilePath $log -Append
& $nasm -f bin -DBOOTROM -o $bin $asm 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log -Append
if ($LASTEXITCODE -ne 0) {
  'NASM FAIL' | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART BOOTROM TEST FAIL'; exit 1
}
$bytes = [System.IO.File]::ReadAllBytes($bin)
if ($bytes.Length -ne 65536) {
  "BAD BOOT ROM SIZE: $($bytes.Length) bytes (expected 65536)" | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART BOOTROM TEST FAIL'; exit 1
}

# Cross-check binary against the RTL constants.
$rtlText = [System.IO.File]::ReadAllText($romRtl)
$pattern = "(?m)^\s*12'h([0-9A-Fa-f]{3}):\s*rom_line_f\s*=\s*128'h([0-9A-Fa-f]{32});"
$rtlLines = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($m in [regex]::Matches($rtlText, $pattern)) {
  $rtlLines[$m.Groups[1].Value.ToUpper()] = $m.Groups[2].Value.ToUpper()
}
$checked = 0
$bad = 0
for ($line = 0; $line -lt 4096; $line++) {
  $allNop = $true
  for ($j = 0; $j -lt 16; $j++) {
    if ($bytes[$line * 16 + $j] -ne 0x90) { $allNop = $false; break }
  }
  $key = '{0:X3}' -f $line
  if ($allNop) {
    if ($rtlLines.ContainsKey($key)) {
      "ROM MISMATCH line $key : RTL has an entry but image is NOP fill" | Tee-Object -FilePath $log -Append
      $bad++
    }
    continue
  }
  $hex = New-Object System.Text.StringBuilder
  for ($j = 15; $j -ge 0; $j--) { [void]$hex.Append(('{0:X2}' -f $bytes[$line * 16 + $j])) }
  $expected = $hex.ToString()
  if (-not $rtlLines.ContainsKey($key)) {
    "ROM MISMATCH line $key : missing in RTL, expected 128'h$expected" | Tee-Object -FilePath $log -Append
    $bad++
  } elseif ($rtlLines[$key] -ne $expected) {
    "ROM MISMATCH line $key : RTL=128'h$($rtlLines[$key]) expected=128'h$expected" | Tee-Object -FilePath $log -Append
    $bad++
  } else {
    $checked++
  }
}
if (($bad -ne 0) -or ($checked -ne $rtlLines.Count)) {
  "BOOTROM_IMAGE_CHECK FAIL: checked=$checked rtl_entries=$($rtlLines.Count) bad=$bad" | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART BOOTROM TEST FAIL'; exit 1
}
"BOOTROM_IMAGE_CHECK PASS: 65536-byte image, $checked non-NOP lines match RTL constants, all other lines are default NOP fill" | Tee-Object -FilePath $log -Append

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
  (Join-Path $root 'sim\tb_xianli32_soc_bootrom.sv')
)
'== building xianli32_soc boot ROM test ==' | Tee-Object -FilePath $log -Append
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_soc_bootrom --Mdir $obj -o xianli32_soc_bootrom.exe --build-jobs 2 @files 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log -Append
if ($LASTEXITCODE -ne 0) {
  'BUILD FAIL' | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART BOOTROM TEST FAIL'; exit 1
}

'== running xianli32_soc boot ROM test ==' | Tee-Object -FilePath $log -Append
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_soc_bootrom.exe') 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log -Append
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) {
  'SOC UART BOOTROM TEST FAIL' | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART BOOTROM TEST FAIL'; exit 1
}
if (-not (Select-String -Path $log -SimpleMatch 'RESULT PASS' -Quiet)) {
  'RESULT PASS line missing from log' | Tee-Object -FilePath $log -Append
  Write-Output 'SOC UART BOOTROM TEST FAIL'; exit 1
}
exit 0
