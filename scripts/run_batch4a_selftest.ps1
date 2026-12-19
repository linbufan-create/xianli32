# run_batch4a_selftest.ps1 -- assemble, build and run the Batch 4A directed
# self-tests in the isolated build/c190_batch4a directory. ASCII only.
# Usage: run_batch4a_selftest.ps1 [-Only <testname>] [-Rebuild] [-Verbose]
param(
  [string]$Only = '',
  [switch]$Rebuild,
  [switch]$Verbose
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_batch4a'
$exe = Join-Path $obj 'xianli32_batch4a.exe'
New-Item -ItemType Directory -Force -Path $build | Out-Null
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
    (Join-Path $root 'sim\tb_xianli32_batch4a.sv')
  )
  Write-Output '== building xianli32_core batch4a selftest bench =='
  & $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_batch4a --Mdir $obj -o xianli32_batch4a.exe --build-jobs 2 @files | Select-Object -Last 4
  if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
}

# Each entry: name, source asm, plusargs (TEST=..., optional -DNASM=...).
$cases = @(
  @{ Name = 'ring3'; Src = 'batch4a_ring3.asm'; Test = 'ring3'; Defs = @() },
  @{ Name = 'tss';   Src = 'batch4a_tss.asm';   Test = 'tss';   Defs = @() }
)
$failed = 0
Push-Location $root
try {
  foreach ($c in $cases) {
    if ($Only -ne '' -and $Only -ne $c.Name) { continue }
    $bin = Join-Path $build ($c.Name + '.bin')
    $hex = Join-Path $build ($c.Name + '.hex')
    $lst = Join-Path $build ($c.Name + '.lst')
    $nargs = @('-f', 'bin', '-l', $lst, '-o', $bin)
    foreach ($d in $c.Defs) { $nargs += ('-D' + $d) }
    $nargs += (Join-Path $root ('sim\tests\' + $c.Src))
    & $nasm @nargs
    if ($LASTEXITCODE -ne 0) { Write-Output ('NASM FAIL ' + $c.Name); $failed++; continue }
    $nbytes = Convert-BinToHex $bin $hex
    Write-Output ('== RUN ' + $c.Name + ' (bin bytes=' + $nbytes + ') ==')
    $rargs = @(('+HEX=' + $hex), ('+TEST=' + $c.Test))
    if ($Verbose) { $rargs += '+VERBOSE' }
    & $exe @rargs
    $rc = $LASTEXITCODE
    if ($rc -ne 0) { Write-Output ('CASE FAIL ' + $c.Name + ' rc=' + $rc); $failed++ }
    else { Write-Output ('CASE PASS ' + $c.Name) }
  }
} finally {
  Pop-Location
}
if ($failed -ne 0) { Write-Output ('BATCH4A SELFTEST FAIL failed=' + $failed); exit 1 }
Write-Output 'BATCH4A SELFTEST PASS'
exit 0
