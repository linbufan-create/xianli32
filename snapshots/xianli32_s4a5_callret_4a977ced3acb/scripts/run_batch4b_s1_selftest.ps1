# run_batch4b_s1_selftest.ps1 -- assemble, build and run the Batch 4B S1
# directed self-tests in isolated build/obj_batch4b_s1. Wrapper log goes to
# logs_s1/ via the caller; per-case raw logs are kept in logs_s1/<name>.log.
# ASCII only. Usage: run_batch4b_s1_selftest.ps1 [-Only <name>] [-Rebuild] [-Verbose]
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
$obj = Join-Path $build 'obj_batch4b_s1'
$exe = Join-Path $obj 'xianli32_batch4b_s1.exe'
$logs = Join-Path $root 'logs_s1'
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
    (Join-Path $root 'sim\tb_xianli32_batch4b_s1.sv')
  )
  Write-Output '== building xianli32_core batch4b s1 selftest bench =='
  & $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --top-module tb_xianli32_batch4b_s1 --Mdir $obj -o xianli32_batch4b_s1.exe --build-jobs 2 @files | Select-Object -Last 4
  if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
}

# Each entry: name, source asm, +TEST= name.
$cases = @(
  @{ Name = 'basic'; Src = 'batch4b_s1_basic.asm'; Test = 'basic' },
  @{ Name = 'faults'; Src = 'batch4b_s1_faults.asm'; Test = 'faults' },
  @{ Name = 'enter'; Src = 'batch4b_s1_enter.asm'; Test = 'enter' }
)
$failed = 0
Push-Location $root
try {
  foreach ($c in $cases) {
    if ($Only -ne '' -and $Only -ne $c.Name) { continue }
    $bin = Join-Path $build ('s1_' + $c.Name + '.bin')
    $hex = Join-Path $build ('s1_' + $c.Name + '.hex')
    $lst = Join-Path $build ('s1_' + $c.Name + '.lst')
    $nargs = @('-f', 'bin', '-l', $lst, '-o', $bin, ('-I' + (Join-Path $root 'sim\tests') + '\'))
    $nargs += (Join-Path $root ('sim\tests\' + $c.Src))
    & $nasm @nargs
    if ($LASTEXITCODE -ne 0) { Write-Output ('NASM FAIL ' + $c.Name); $failed++; continue }
    $nbytes = Convert-BinToHex $bin $hex
    Write-Output ('== RUN ' + $c.Name + ' (bin bytes=' + $nbytes + ') ==')
    $rargs = @(('+HEX=' + $hex), ('+TEST=' + $c.Test), '+MAXC=20000000')
    if ($Verbose) { $rargs += '+VERBOSE' }
    $log = Join-Path $logs ($c.Name + '.log')
    & $exe @rargs 2>&1 | ForEach-Object { $_.ToString() } | Tee-Object -FilePath $log | ForEach-Object { Write-Output $_ }
    $rc = $LASTEXITCODE
    if ($rc -ne 0) { Write-Output ('CASE FAIL ' + $c.Name + ' rc=' + $rc); $failed++ }
    else { Write-Output ('CASE PASS ' + $c.Name) }
  }
} finally {
  Pop-Location
}
if ($failed -ne 0) { Write-Output ('BATCH4B S1 SELFTEST FAIL failed=' + $failed); exit 1 }
Write-Output 'BATCH4B S1 SELFTEST PASS'
exit 0
