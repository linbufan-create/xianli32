# run_batch4a_neg_selftest.ps1 -- Batch 4A independent negative self-tests
# (TSS stack-switch #TS/#DF, outer IRETD error matrix, execute-only CS gate
# and same-level IRETD). Builds only inside this isolated project copy.
# ASCII only. Usage: run_batch4a_neg_selftest.ps1 [-Only <name>] [-Rebuild] [-Log <file>]
param(
  [string]$Only = '',
  [switch]$Rebuild,
  [string]$Log = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if ($Log -ne '') {
  $logPath = $Log
  if (-not [System.IO.Path]::IsPathRooted($logPath)) { $logPath = Join-Path $root $logPath }
  $logDir = Split-Path -Parent $logPath
  if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }
  Start-Transcript -Path $logPath -Force | Out-Null
}
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_batch4a_neg'
$exe = Join-Path $obj 'xianli32_batch4a_neg.exe'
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
    (Join-Path $root 'sim\tb_xianli32_batch4a_neg.sv')
  )
  Write-Output '== building xianli32_core batch4a NEGATIVE selftest bench =='
  & $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module tb_xianli32_batch4a_neg --Mdir $obj -o xianli32_batch4a_neg.exe --build-jobs 2 @files | Select-Object -Last 4
  if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAIL'; if ($Log -ne '') { Stop-Transcript | Out-Null }; exit 1 }
}

# Each entry: Name, Src, Test, Defs, Extra plusargs.
$cases = @(
  @{ Name = 'ring3'; Src = 'batch4a_ring3.asm'; Test = 'ring3'; Defs = @(); Extra = @() },
  @{ Name = 'tss';   Src = 'batch4a_tss.asm';   Test = 'tss';   Defs = @(); Extra = @() },
  @{ Name = 'neg_iret'; Src = 'batch4a_neg_iret_outer.asm'; Test = 'neg_iret'; Defs = @(); Extra = @('+FORBID=1800') },
  @{ Name = 'neg_gate'; Src = 'batch4a_neg_gate.asm'; Test = 'neg_gate'; Defs = @(); Extra = @() }
)
$tssErrs = @('0', '28', '0', '10', '1c', '200', '40', '30', '38', '48', '10', '10')
for ($i = 1; $i -le 12; $i++) {
  $extra = @('+FORBID=3000', ('+ERR=' + $tssErrs[$i - 1]))
  if ($i -eq 2) { $extra += '+FORCE_SHORT' }
  $cases += @{ Name = ('neg_tss_' + $i); Src = 'batch4a_neg_tss.asm'; Test = 'neg_tss'; Defs = @('CASE=' + $i); Extra = $extra }
}
$failed = 0
Push-Location $root
try {
  foreach ($c in $cases) {
    if ($Only -ne '' -and $Only -ne $c.Name) { continue }
    $bin = Join-Path $build ('batch4a_neg_' + $c.Name + '.bin')
    $hex = Join-Path $build ('batch4a_neg_' + $c.Name + '.hex')
    $lst = Join-Path $build ('batch4a_neg_' + $c.Name + '.lst')
    $nargs = @('-f', 'bin', '-l', $lst, '-o', $bin)
    foreach ($d in $c.Defs) { $nargs += ('-D' + $d) }
    $nargs += (Join-Path $root ('sim\tests\' + $c.Src))
    & $nasm @nargs
    if ($LASTEXITCODE -ne 0) { Write-Output ('NASM FAIL ' + $c.Name); $failed++; continue }
    $nbytes = Convert-BinToHex $bin $hex
    Write-Output ('== RUN ' + $c.Name + ' (bin bytes=' + $nbytes + ') ==')
    $rargs = @(('+HEX=' + $hex), ('+TEST=' + $c.Test))
    foreach ($e in $c.Extra) { $rargs += $e }
    & $exe @rargs
    $rc = $LASTEXITCODE
    if ($rc -ne 0) { Write-Output ('CASE FAIL ' + $c.Name + ' rc=' + $rc); $failed++ }
    else { Write-Output ('CASE PASS ' + $c.Name) }
  }
} finally {
  Pop-Location
}
if ($failed -ne 0) { Write-Output ('BATCH4A NEG SELFTEST FAIL failed=' + $failed); if ($Log -ne '') { Stop-Transcript | Out-Null }; exit 1 }
Write-Output 'BATCH4A NEG SELFTEST PASS'
if ($Log -ne '') { Stop-Transcript | Out-Null }
exit 0
