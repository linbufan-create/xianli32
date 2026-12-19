# run_batch4b_s2_selftest.ps1 -- assemble, build and run the Batch 4B S2
# directed self-test in isolated build/obj_batch4b_s2. ASCII only.
# Usage: run_batch4b_s2_selftest.ps1 [-Rebuild] [-Verbose] [-MaxC <n>]
param(
  [switch]$Rebuild,
  [switch]$Verbose,
  [int]$MaxC = 60000000
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_batch4b_s2'
$exe = Join-Path $obj 'xianli32_batch4b_s2.exe'
$logs = Join-Path $root 'logs_s2'
New-Item -ItemType Directory -Force -Path $build | Out-Null
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$nasm = (Get-Command nasm -ErrorAction SilentlyContinue).Source
if (-not $nasm) { $nasm = 'C:\Strawberry\c\bin\nasm.exe' }

function Convert-BinToHex([string]$bin, [string]$hex) {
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
  return $bytes.Length
}

if ($Rebuild -or -not (Test-Path $exe)) {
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
    (Join-Path $root 'sim\tb_xianli32_batch4b_s2.sv')
  )
  Write-Output '== building xianli32_core batch4b s2 selftest bench =='
  & $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --top-module tb_xianli32_batch4b_s2 --Mdir $obj -o xianli32_batch4b_s2.exe --build-jobs 2 @files 2>&1 | Tee-Object -FilePath (Join-Path $logs 'build_s2.log') | Select-Object -Last 6
  if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
}

$failed = 0
Push-Location $root
try {
  $bin = Join-Path $build 's2_main.bin'
  $hex = Join-Path $build 's2_main.hex'
  $lst = Join-Path $build 's2_main.lst'
  $nargs = @('-f', 'bin', '-l', $lst, '-o', $bin, ('-I' + (Join-Path $root 'sim\tests') + '\'))
  $nargs += (Join-Path $root 'sim\tests\batch4b_s2_main.asm')
  & $nasm @nargs 2>&1 | Tee-Object -FilePath (Join-Path $logs 'nasm_s2.log')
  if ($LASTEXITCODE -ne 0) { Write-Output 'NASM FAIL s2_main'; exit 1 }
  $nbytes = Convert-BinToHex $bin $hex
  Write-Output ('== RUN s2_main (bin bytes=' + $nbytes + ', user blob bytes=' + (0) + ') ==')
  $rargs = @(('+HEX=' + $hex), '+TEST=s2_main', ('+MAXC=' + $MaxC))
  if ($Verbose) { $rargs += '+VERBOSE' }
  $log = Join-Path $logs 's2_main.log'
  & $exe @rargs 2>&1 | ForEach-Object { $_.ToString() } | Tee-Object -FilePath $log | Select-Object -Last 40
  $rc = $LASTEXITCODE
  if ($rc -ne 0) { Write-Output ('CASE FAIL s2_main rc=' + $rc); $failed++ }
  else { Write-Output 'CASE PASS s2_main' }
} finally {
  Pop-Location
}
if ($failed -ne 0) { Write-Output ('BATCH4B S2 SELFTEST FAIL failed=' + $failed); exit 1 }
Write-Output 'BATCH4B S2 SELFTEST PASS'
exit 0
