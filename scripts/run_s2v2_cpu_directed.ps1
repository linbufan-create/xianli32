# run_s2v2_cpu_directed.ps1 -- assemble and run CPU-level S2-v2 directed test.
# Usage: pwsh -NoProfile -File run_s2v2_cpu_directed.ps1 [-RtlDir rtl|old_rtl_ref] [-Tag new|old]
param(
  [string]$RtlDir = 'rtl',
  [string]$Tag = 'new',
  [int]$MaxC = 20000000
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot '_env_tools.ps1')
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$nasm = 'C:\Strawberry\c\bin\nasm.exe'
$build = Join-Path $root 'build'
New-Item -ItemType Directory -Force -Path $build | Out-Null
$obj = Join-Path $build ('obj_s2v2_cpu_' + $Tag)
$exe = Join-Path $obj 'xianli32_s2v2_cpu.exe'
$log = Join-Path $build ('s2v2_cpu_' + $Tag + '.log')
$rtlBase = Join-Path $root 'rtl'
$rtlAlt = Join-Path $root $RtlDir
function Pick-Rtl([string]$name) {
  $alt = Join-Path $rtlAlt $name
  if (Test-Path $alt) { return $alt }
  return (Join-Path $rtlBase $name)
}
$files = @(
  (Pick-Rtl 'xianli32_pkg.sv'),
  (Pick-Rtl 'xianli32_dec_pkg.sv'),
  (Pick-Rtl 'xianli32_alu.sv'),
  (Pick-Rtl 'xianli32_decoder.sv'),
  (Pick-Rtl 'xianli32_mem.sv'),
  (Pick-Rtl 'xianli32_muldiv.sv'),
  (Pick-Rtl 'xianli32_mmu.sv'),
  (Pick-Rtl 'xianli32_tlb.sv'),
  (Pick-Rtl 'xianli32_core.sv'),
  (Join-Path $root 'sim\tb_xianli32_s2v2_cpu.sv')
)
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
Write-Output ('=== build (RtlDir=' + $RtlDir + ', Tag=' + $Tag + ') ===')
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --top-module tb_xianli32_s2v2_cpu --Mdir $obj -o xianli32_s2v2_cpu.exe --build-jobs 2 @files 2>&1 | Select-Object -Last 4
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
$bin = Join-Path $build ('s2v2_cpu_main_' + $Tag + '.bin')
$hex = Join-Path $build ('s2v2_cpu_main_' + $Tag + '.hex')
$lst = Join-Path $build ('s2v2_cpu_main_' + $Tag + '.lst')
& $nasm -f bin -l $lst -o $bin ('-I' + (Join-Path $root 'sim\tests') + '\') (Join-Path $root 'sim\tests\s2v2_cpu_main.asm') 2>&1 | Tee-Object -FilePath (Join-Path $build ('s2v2_cpu_nasm_' + $Tag + '.log'))
if ($LASTEXITCODE -ne 0) { Write-Output 'NASM FAIL'; exit 1 }
$bytes = [System.IO.File]::ReadAllBytes($bin)
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('@1000')
for ($i = 0; $i -lt $bytes.Length; $i += 16) {
  $chunk = @()
  for ($j = $i; $j -lt [Math]::Min($i + 16, $bytes.Length); $j++) { $chunk += $bytes[$j].ToString('X2') }
  $lines.Add(($chunk -join ' '))
}
[System.IO.File]::WriteAllLines($hex, $lines)
Write-Output ('=== run (Tag=' + $Tag + ', bin bytes=' + $bytes.Length + ') ===')
& $exe ('+HEX=' + $hex) ('+TEST=s2v2_cpu_' + $Tag) ('+MAXC=' + $MaxC) 2>&1 | ForEach-Object { $_.ToString() } | Tee-Object -FilePath $log | Select-Object -Last 80
$rc = $LASTEXITCODE
Write-Output ('=== end (Tag=' + $Tag + ') sim_rc=' + $rc + ' log=' + $log + ' ===')
exit $rc
