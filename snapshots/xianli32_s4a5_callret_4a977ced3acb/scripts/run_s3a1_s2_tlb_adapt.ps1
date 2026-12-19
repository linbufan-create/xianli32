# run_s3a1_s2_tlb_adapt.ps1 -- S3a-1 TLB adaptation of the frozen Batch 4B S2
# directed self-test. Same TB checks as sim/tb_xianli32_batch4b_s2.sv; the
# asm (sim/tests/batch4b_s2_main_tlb.asm) differs only by explicit INVLPG /
# CR3-reload invalidation after each pte update while paging is enabled.
# Also supports -OriginalAsm to run the UNMODIFIED s2_main.hex against the
# TLB-observing TB (used as evidence for the expected stale-mapping red).
# Usage: run_s3a1_s2_tlb_adapt.ps1 [-OriginalAsm] [-Trace 0|1|2] [-MaxC n] [-Rebuild]
param(
  [switch]$OriginalAsm,
  [int]$Trace = 0,
  [int]$MaxC = 60000000,
  [switch]$Rebuild
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_s3a1_s2_tlb_adapt'
$exe = Join-Path $obj 'xianli32_s3a1_s2_tlb_adapt.exe'
$logs = Join-Path $root 'logs_s3a1'
New-Item -ItemType Directory -Force -Path $build, $logs | Out-Null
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
    (Join-Path $root 'sim\tb_xianli32_s3a1_s2_tlb_adapt.sv')
  )
  Write-Output '== building xianli32_core S3a-1 S2-TLB-adapt bench =='
  & $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --top-module tb_xianli32_s3a1_s2_tlb_adapt --Mdir $obj -o xianli32_s3a1_s2_tlb_adapt.exe --build-jobs 2 @files 2>&1 | Tee-Object -FilePath (Join-Path $logs 'build_s2_tlb_adapt.log') | Select-Object -Last 6
  if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; exit 1 }
}

Push-Location $root
try {
  if (-not $OriginalAsm) {
    $bin = Join-Path $build 's2_main_tlb.bin'
    $hex = Join-Path $build 's2_main_tlb.hex'
    $lst = Join-Path $build 's2_main_tlb.lst'
    $nargs = @('-f', 'bin', '-l', $lst, '-o', $bin, ('-I' + (Join-Path $root 'sim\tests') + '\'))
    $nargs += (Join-Path $root 'sim\tests\batch4b_s2_main_tlb.asm')
    & $nasm @nargs 2>&1 | Tee-Object -FilePath (Join-Path $logs 'nasm_s2_tlb_adapt.log')
    if ($LASTEXITCODE -ne 0) { Write-Output 'NASM FAIL s2_main_tlb'; exit 1 }
    $nbytes = Convert-BinToHex $bin $hex
    Write-Output ('== RUN s2_main_tlb (bin bytes=' + $nbytes + ') ==')
    $rargs = @(('+HEX=' + $hex), '+TEST=s2_main_tlb_adapt', ('+MAXC=' + $MaxC), ('+TLBTRACE=' + $Trace))
    $log = Join-Path $logs 's2_tlb_adapt_run.log'
    & $exe @rargs 2>&1 | ForEach-Object { $_.ToString() } | Tee-Object -FilePath $log | Select-Object -Last 45
    $rc = $LASTEXITCODE
    if ($rc -ne 0) { Write-Output ('CASE FAIL s2_main_tlb_adapt rc=' + $rc); exit 1 }
    Write-Output 'CASE PASS s2_main_tlb_adapt'
  } else {
    $hex = Join-Path $build 's2_main.hex'
    if ($Trace -eq 0) { $Trace = 1 }
    $log = Join-Path $logs ('red_evidence\orig_s2_asm_on_tlb_rtl_TLBTRACE' + $Trace + '_red.log')
    $rargs = @(('+HEX=' + $hex), '+TEST=s2_main_orig_on_tlb_rtl', ('+MAXC=' + $MaxC), ('+TLBTRACE=' + $Trace))
    & $exe @rargs 2>&1 | ForEach-Object { $_.ToString() } | Tee-Object -FilePath $log | Select-Object -Last 12
    $rc = $LASTEXITCODE
    Write-Output ('original s2 asm on S3a-1 RTL rc=' + $rc + ' (expected red: stale TLB entry)')
    exit $rc
  }
} finally {
  Pop-Location
}
exit 0
