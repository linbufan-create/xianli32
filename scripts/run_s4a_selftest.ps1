# run_s4a_selftest.ps1 -- assemble, build and run the S4a wakeable HLT test.
# ASCII only. Uses the isolated build/obj_s4a_selftest directory.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_s4a_selftest'
$log = Join-Path $build 's4a_selftest.log'
New-Item -ItemType Directory -Force -Path $build | Out-Null

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$bin = Join-Path $build 's4a_smoke.bin'
$hex = Join-Path $build 's4a_smoke.hex'
$asm = Join-Path $root 'sim\tests\s4a_smoke.asm'
$lst = Join-Path $build 's4a_smoke.lst'
& $nasm -f bin -l $lst -o $bin $asm
if ($LASTEXITCODE -ne 0) { Write-Output 'NASM FAIL'; exit 1 }
$bytes = [System.IO.File]::ReadAllBytes($bin)
Write-Output ("assembled s4a_smoke.bin: {0} bytes at 0x1000" -f $bytes.Length)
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
  (Join-Path $root 'sim\tb_xianli32_s4a.sv')
)
Write-Output '== building xianli32_core S4a wakeable-HLT selftest =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --public-flat-rw --top-module tb_xianli32_s4a --Mdir $obj -o xianli32_s4a.exe --build-jobs 2 @files 2>&1 | Select-Object -Last 8
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
Write-Output '== running xianli32_core S4a selftest =='
Push-Location $root
try {
  if (Test-Path $log) { Remove-Item -Force $log }
  & (Join-Path $obj 'xianli32_s4a.exe') 2>&1 | Tee-Object -FilePath $log | Select-Object -Last 40
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) { Write-Output 'S4A SELFTEST FAIL'; exit 1 }
if (-not (Select-String -Path $log -Pattern 'RESULT PASS' -Quiet)) { Write-Output 'S4A SELFTEST FAIL (no RESULT PASS)'; exit 1 }
Write-Output 'S4A SELFTEST PASS'
exit 0
