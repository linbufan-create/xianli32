# run_moffs_selftest.ps1 -- assemble and run directed A0/A1/A2/A3 moffs test.
# ASCII only. Requires NASM on PATH (or Strawberry Perl's nasm).
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_moffs_selftest'
New-Item -ItemType Directory -Force -Path $build | Out-Null

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$bin = Join-Path $build 'moffs_selftest.bin'
$hex = Join-Path $build 'moffs_selftest.hex'
& $nasm -f bin -o $bin (Join-Path $root 'sim\tests\moffs_selftest.asm')
if ($LASTEXITCODE -ne 0) { Write-Output 'NASM FAIL'; exit 1 }
$bytes = [System.IO.File]::ReadAllBytes($bin)
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('@1000')
for ($i = 0; $i -lt $bytes.Length; $i += 16) {
  $chunk = @()
  for ($j = $i; $j -lt [Math]::Min($i + 16, $bytes.Length); $j++) {
    $chunk += $bytes[$j].ToString('X2')
  }
  $lines.Add(($chunk -join ' '))
}
[System.IO.File]::WriteAllLines($hex, $lines)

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
  (Join-Path $root 'sim\tb_xianli32_moffs.sv')
)
Write-Output '== building xianli32_core moffs selftest =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_moffs --Mdir $obj -o xianli32_moffs.exe --build-jobs 2 @files 2>&1 | Select-Object -Last 2
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
Write-Output '== running xianli32_core moffs selftest =='
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_moffs.exe')
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) { Write-Output 'MOFFS SELFTEST FAIL'; exit 1 }
Write-Output '== running illegal LOCK prefix negative tests (F0 A0..A3) =='
for ($case = 0; $case -lt 4; $case++) {
  & (Join-Path $obj 'xianli32_moffs.exe') "+ILLEGAL=$case"
  if ($LASTEXITCODE -ne 0) { Write-Output "MOFFS ILLEGAL PREFIX CASE $case FAIL"; exit 1 }
}
Write-Output 'MOFFS SELFTEST ALL PASS (positive + 4 illegal prefix cases)'
exit 0
