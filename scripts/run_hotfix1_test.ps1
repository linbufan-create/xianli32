# run_hotfix1_test.ps1 -- run the frozen hotfix1 directed test (D1/D2/O1/O2/D3)
# from hotfix1_snapshot/ against the RTL in this isolated proj copy.
# ASCII only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_hotfix1'
New-Item -ItemType Directory -Force -Path $build | Out-Null
$hexdir = Join-Path $root 'build'
New-Item -ItemType Directory -Force -Path $hexdir | Out-Null

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$bin = Join-Path $build 'hotfix_width_selftest.bin'
$hex = Join-Path $hexdir 'hotfix_width_selftest.hex'
& $nasm -f bin -o $bin (Join-Path $root 'hotfix1_snapshot\hotfix_width_selftest.asm')
if ($LASTEXITCODE -ne 0) { Write-Output 'NASM FAIL'; exit 1 }
$bytes = [System.IO.File]::ReadAllBytes($bin)
Write-Output ("assembled hotfix_width_selftest.bin: {0} bytes at 0x1000" -f $bytes.Length)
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
  (Join-Path $root 'hotfix1_snapshot\tb_xianli32_hotfix.sv')
)
Write-Output '== building xianli32_core hotfix1 directed test =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_hotfix --Mdir $obj -o xianli32_hotfix.exe --build-jobs 2 @files | Select-Object -Last 4
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
Write-Output '== running xianli32_core hotfix1 directed test =='
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_hotfix.exe') +VERBOSE
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) { Write-Output 'HOTFIX1 DIRECTED FAIL'; exit 1 }
Write-Output 'HOTFIX1 DIRECTED PASS'
exit 0
