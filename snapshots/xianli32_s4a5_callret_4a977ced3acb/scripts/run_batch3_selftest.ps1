# run_batch3_selftest.ps1 -- assemble, build and run the directed batch 3
# self-test in the isolated build/c190_batch3 directory. ASCII only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_batch3'
New-Item -ItemType Directory -Force -Path $build | Out-Null

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$bin = Join-Path $build 'batch3.bin'
$hex = Join-Path $build 'batch3.hex'
$lst = Join-Path $build 'batch3.lst'
& $nasm -f bin -l $lst -o $bin (Join-Path $root 'sim\tests\batch3_selftest.asm')
if ($LASTEXITCODE -ne 0) { Write-Output 'NASM FAIL (main)'; exit 1 }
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
Write-Output ("assembled batch3.bin bytes=" + $bytes.Length)

$binrm = Join-Path $build 'batch3_rm.bin'
$hexrm = Join-Path $build 'batch3_rm.hex'
$lst_rm = Join-Path $build 'batch3_rm.lst'
& $nasm -f bin -l $lst_rm -o $binrm (Join-Path $root 'sim\tests\batch3_rm.asm')
if ($LASTEXITCODE -ne 0) { Write-Output 'NASM FAIL (rm)'; exit 1 }
$bytesrm = [System.IO.File]::ReadAllBytes($binrm)
$linesrm = New-Object System.Collections.Generic.List[string]
$linesrm.Add('@30000')
for ($i = 0; $i -lt $bytesrm.Length; $i += 16) {
  $chunk = @()
  for ($j = $i; $j -lt [Math]::Min($i + 16, $bytesrm.Length); $j++) {
    $chunk += $bytesrm[$j].ToString('X2')
  }
  $linesrm.Add(($chunk -join ' '))
}
[System.IO.File]::WriteAllLines($hexrm, $linesrm)
$lines.Add('@30000')
for ($i = 1; $i -lt $linesrm.Count; $i++) { $lines.Add($linesrm[$i]) }
[System.IO.File]::WriteAllLines($hex, $lines)
Write-Output ("assembled batch3_rm.bin bytes=" + $bytesrm.Length)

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
  (Join-Path $root 'sim\tb_xianli32_batch3.sv')
)
Write-Output '== building xianli32_core batch3 selftest =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_batch3 --Mdir $obj -o xianli32_batch3.exe --build-jobs 2 @files | Select-Object -Last 4
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
Write-Output '== running xianli32_core batch3 selftest =='
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_batch3.exe')
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) { Write-Output 'BATCH3 SELFTEST FAIL'; exit 1 }
Write-Output 'BATCH3 SELFTEST PASS'
exit 0
