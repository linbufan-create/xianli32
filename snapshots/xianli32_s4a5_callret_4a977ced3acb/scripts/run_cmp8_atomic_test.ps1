# run_cmp8_atomic_test.ps1 -- assemble, build and run the directed CMPXCHG8B
# m64 atomicity bench from the private c190_cmp8_fix project copy.
# Outputs: build/cmp8_atomic.{bin,hex,lst}, build/obj_cmp8_atomic.
# Extra arguments are forwarded to the executable (+BASELINE checks the old
# half-commit signature; +DELAY_RSP uses a one-cycle registered dmem response;
# +VERBOSE is accepted by the bench). ASCII only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_cmp8_atomic'
New-Item -ItemType Directory -Force -Path $build | Out-Null

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$bin = Join-Path $build 'cmp8_atomic.bin'
$hex = Join-Path $build 'cmp8_atomic.hex'
$lst = Join-Path $build 'cmp8_atomic.lst'
& $nasm -f bin -l $lst -o $bin (Join-Path $root 'sim\tests\cmp8_atomic.asm')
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
Write-Output ("assembled cmp8_atomic.bin bytes=" + $bytes.Length)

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
  (Join-Path $root 'sim\tb_xianli32_cmp8_atomic.sv')
)
Write-Output '== building xianli32_core CMPXCHG8B atomic test =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-TIMESCALEMOD --top-module tb_xianli32_cmp8_atomic --Mdir $obj -o xianli32_cmp8_atomic.exe --build-jobs 2 @files
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
Write-Output '== running xianli32_core CMPXCHG8B atomic test =='
Push-Location $root
try {
  & (Join-Path $obj 'xianli32_cmp8_atomic.exe') @args
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) { Write-Output 'CMP8 ATOMIC TEST FAIL'; exit 1 }
Write-Output 'CMP8 ATOMIC TEST PASS'
exit 0
