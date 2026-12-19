# run_batch2_neg.ps1 -- assemble, build and run the batch 2 negative /
# fault-ordering test from the private batch2 project snapshot. Private
# outputs: build/c190_batch2/{batch2_neg.bin,batch2_neg.hex,batch2_neg.lst,
# obj_neg}. ASCII only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$mainroot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $root))
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_neg'
New-Item -ItemType Directory -Force -Path $build | Out-Null

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$bin = Join-Path $build 'batch2_neg.bin'
$hex = Join-Path $build 'batch2_neg.hex'
$lst = Join-Path $build 'batch2_neg.lst'
& $nasm -f bin -l $lst -o $bin (Join-Path $root 'sim\tests\batch2_neg.asm')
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
Write-Output ("assembled batch2_neg.bin bytes=" + $bytes.Length)

if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
$files = @(
  (Join-Path $root 'rtl\xianli32_pkg.sv'),
  (Join-Path $root 'rtl\xianli32_dec_pkg.sv'),
  (Join-Path $root 'rtl\xianli32_alu.sv'),
  (Join-Path $root 'rtl\xianli32_decoder.sv'),
  (Join-Path $root 'rtl\xianli32_mem.sv'),
  (Join-Path $root 'rtl\xianli32_muldiv.sv'),
  (Join-Path $root 'rtl\xianli32_core.sv'),
  (Join-Path $root 'sim\tb_xianli32_batch2_neg.sv')
)
Write-Output '== building xianli32_core batch2 negative test =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-TIMESCALEMOD --top-module tb_xianli32_batch2_neg --Mdir $obj -o xianli32_batch2_neg.exe --build-jobs 0 @files
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
Write-Output '== running xianli32_core batch2 negative test =='
Push-Location $mainroot
try {
  & (Join-Path $obj 'xianli32_batch2_neg.exe') @args
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) { Write-Output 'BATCH2 NEG TEST FAIL'; exit 1 }
Write-Output 'BATCH2 NEG TEST PASS'
exit 0
