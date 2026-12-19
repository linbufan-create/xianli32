# run_far_flags_test.ps1 -- assemble, build and run the flags + far CALL/RETF self-test.
# ASCII only. Requires NASM on PATH (Strawberry Perl's nasm is used here).
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_far_flags_test'
$log = Join-Path $build 'far_flags_test.log'
New-Item -ItemType Directory -Force -Path $build | Out-Null

$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }
$bin = Join-Path $build 'far_flags_smoke.bin'
$hex = Join-Path $build 'far_flags_smoke.hex'
& $nasm -f bin -o $bin (Join-Path $root 'sim\tests\far_flags_smoke.asm')
if ($LASTEXITCODE -ne 0) { Write-Output 'NASM FAIL'; exit 1 }
$bytes = [System.IO.File]::ReadAllBytes($bin)
Write-Output ("assembled far_flags_smoke.bin: {0} bytes at 0x1000" -f $bytes.Length)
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
  (Join-Path $root 'sim\tb_xianli32_far_flags.sv')
)
Write-Output '== building xianli32_core far-flags selftest =='
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --public-flat-rw --top-module tb_xianli32_far_flags --Mdir $obj -o xianli32_far_flags.exe --build-jobs 2 @files | Select-Object -Last 6
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
Write-Output '== running xianli32_core far-flags selftest =='
Push-Location $root
try {
  if (Test-Path $log) { Remove-Item -Force $log }
  & (Join-Path $obj 'xianli32_far_flags.exe') +VERBOSE 2>&1 | Tee-Object -FilePath $log | Select-Object -Last 30
  $rc = $LASTEXITCODE
} finally {
  Pop-Location
}
if ($rc -ne 0) { Write-Output 'FAR-FLAGS SELFTEST FAIL'; exit 1 }
if (-not (Select-String -Path $log -Pattern 'RESULT PASS' -Quiet)) { Write-Output 'FAR-FLAGS SELFTEST FAIL (no RESULT PASS)'; exit 1 }
exit 0
