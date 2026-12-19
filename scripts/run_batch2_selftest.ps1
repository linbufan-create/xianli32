# run_batch2_selftest.ps1 -- assemble, build and run the directed batch 2
# self-test from the private batch2 project snapshot. Private outputs:
# build/c190_batch2/{batch2.bin,batch2.hex,batch2.lst,obj_selftest}. ASCII only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$mainroot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $root))
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$outdir = Join-Path $build 'c190_batch2'
$obj = Join-Path $outdir 'obj_selftest'
New-Item -ItemType Directory -Force -Path $outdir | Out-Null

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$bin = Join-Path $outdir 'batch2.bin'
$hex = Join-Path $outdir 'batch2.hex'
$lst = Join-Path $outdir 'batch2.lst'
& $nasm -f bin -l $lst -o $bin (Join-Path $root 'sim\tests\batch2_selftest.asm')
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
Write-Output ("assembled batch2.bin bytes=" + $bytes.Length)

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
  (Join-Path $root 'sim\tb_xianli32_batch2_selftest.sv')
)
Write-Output '== building xianli32_core batch2 selftest =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-TIMESCALEMOD --top-module tb_xianli32_batch2_selftest --Mdir $obj -o xianli32_batch2.exe --build-jobs 2 @files
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
Write-Output '== running xianli32_core batch2 selftest =='
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_batch2.exe') @args
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) { Write-Output 'BATCH2 SELFTEST FAIL'; exit 1 }
Write-Output 'BATCH2 SELFTEST PASS'
exit 0
