# run_s3a1_s2v2_cpu_compat.ps1 -- run the S3a-1 adaptation of the frozen S2-v2 CPU directed
# test (same asm, same program, same memory/functional assertions; only the PTE-repeat-count
# expectation is adapted for a TLB: the original "pte80_reads >= 3" (walk-only) is replaced by
# the TLB counting relationship pte80_reads == tlb_fill80, tlb_lookup80 == tlb_fill80 +
# tlb_lookup80_hits, tlb_fill80 == 1 observed from the DUT TLB). See header of the compat TB.
param([int]$MaxC = 20000000, [string]$Tag = 's3a1')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot '_env_tools.ps1')
Initialize-XianliVerilatorEnv
$verilator = Get-XianliVerilatorBin
$nasm = 'C:\Strawberry\c\bin\nasm.exe'
$build = Join-Path $root 'build'
$logs = Join-Path $root 'logs_s3a1'
New-Item -ItemType Directory -Force -Path $build, $logs | Out-Null
$obj = Join-Path $build ('obj_s3a1_s2v2cpu_compat_' + $Tag)
$exe = Join-Path $obj 'xianli32_s2v2_cpu_compat.exe'
$log = Join-Path $logs ('s3a1_s2v2_cpu_compat_' + $Tag + '.log')
$rtl = Join-Path $root 'rtl'
$files = @(
  (Join-Path $rtl 'xianli32_pkg.sv'), (Join-Path $rtl 'xianli32_dec_pkg.sv'),
  (Join-Path $rtl 'xianli32_alu.sv'), (Join-Path $rtl 'xianli32_decoder.sv'),
  (Join-Path $rtl 'xianli32_mem.sv'), (Join-Path $rtl 'xianli32_muldiv.sv'),
  (Join-Path $rtl 'xianli32_mmu.sv'), (Join-Path $rtl 'xianli32_tlb.sv'),
  (Join-Path $rtl 'xianli32_core.sv'),
  (Join-Path $root 'sim\tb_xianli32_s3a1_s2v2_cpu_compat.sv')
)
Set-Content -LiteralPath $log -Value "S3a-1 compat S2-v2 CPU directed tag=$Tag verilator=$verilator" -Encoding utf8
"=== build compat TB (tag=$Tag) ===" | Tee-Object -FilePath $log -Append
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --top-module tb_xianli32_s3a1_s2v2_cpu_compat --Mdir $obj -o xianli32_s2v2_cpu_compat.exe --build-jobs 2 @files 2>&1 | Tee-Object -FilePath (Join-Path $logs 's3a1_s2v2_cpu_compat_verilator_build.log') -Append | Select-Object -Last 3 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0) { "BUILD FAIL" | Tee-Object -FilePath $log -Append; exit 1 }
$bin = Join-Path $build ('s3a1_s2v2_compat_cpu_' + $Tag + '.bin')
$hex = Join-Path $build ('s3a1_s2v2_compat_cpu_' + $Tag + '.hex')
$lst = Join-Path $build ('s3a1_s2v2_compat_cpu_' + $Tag + '.lst')
& $nasm -f bin -l $lst -o $bin ('-I' + (Join-Path $root 'sim\tests') + '\') (Join-Path $root 'sim\tests\s2v2_cpu_main.asm') 2>&1 | Tee-Object -FilePath $log -Append
if ($LASTEXITCODE -ne 0) { "NASM FAIL" | Tee-Object -FilePath $log -Append; exit 1 }
$bytes = [System.IO.File]::ReadAllBytes($bin)
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('@1000')
for ($i = 0; $i -lt $bytes.Length; $i += 16) {
  $chunk = @()
  for ($j = $i; $j -lt [Math]::Min($i + 16, $bytes.Length); $j++) { $chunk += $bytes[$j].ToString('X2') }
  $lines.Add(($chunk -join ' '))
}
[System.IO.File]::WriteAllLines($hex, $lines)
"=== run compat TB (tag=$Tag, bin bytes=$($bytes.Length)) ===" | Tee-Object -FilePath $log -Append
& $exe ('+HEX=' + $hex) ('+TEST=s3a1_compat_s2v2_cpu_' + $Tag) ('+MAXC=' + $MaxC) 2>&1 | ForEach-Object { $_.ToString() } | Tee-Object -FilePath $log -Append | Select-Object -Last 80
$rc = $LASTEXITCODE
"=== end (tag=$Tag) sim_rc=$rc log=$log ===" | Tee-Object -FilePath $log -Append
exit $rc
