# run_s3a1_cpu_directed.ps1 -- assemble and run the CPU-level S3a-1 TLB directed test.
# Usage: pwsh -NoProfile -File run_s3a1_cpu_directed.ps1 [-Tag s3a1] [-MaxC 20000000]
param(
  [string]$Tag = 's3a1',
  [int]$MaxC = 20000000
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot '_env_tools.ps1')
Initialize-XianliVerilatorEnv
$verilator = Get-XianliVerilatorBin
$nasm = 'C:\Strawberry\c\bin\nasm.exe'
$build = Join-Path $root 'build'
$logs = Join-Path $root 'logs_s3a1'
New-Item -ItemType Directory -Force -Path $build, $logs | Out-Null
$obj = Join-Path $build ('obj_s3a1_cpu_' + $Tag)
$exe = Join-Path $obj 'xianli32_s3a1_cpu.exe'
$log = Join-Path $logs ('s3a1_cpu_directed_' + $Tag + '.log')
$rtl = Join-Path $root 'rtl'
$files = @(
  (Join-Path $rtl 'xianli32_pkg.sv'),
  (Join-Path $rtl 'xianli32_dec_pkg.sv'),
  (Join-Path $rtl 'xianli32_alu.sv'),
  (Join-Path $rtl 'xianli32_decoder.sv'),
  (Join-Path $rtl 'xianli32_mem.sv'),
  (Join-Path $rtl 'xianli32_muldiv.sv'),
  (Join-Path $rtl 'xianli32_mmu.sv'),
  (Join-Path $rtl 'xianli32_tlb.sv'),
  (Join-Path $rtl 'xianli32_core.sv'),
  (Join-Path $root 'sim\tb_xianli32_s3a1_cpu.sv')
)
Set-Content -LiteralPath $log -Value "S3a-1 CPU directed TB tag=$Tag verilator=$verilator" -Encoding utf8
"=== build (tag=$Tag) ===" | Tee-Object -FilePath $log -Append
& $verilator --binary --timing +define+TB_HAS_TLB -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --top-module tb_xianli32_s3a1_cpu --Mdir $obj -o xianli32_s3a1_cpu.exe --build-jobs 2 @files 2>&1 | Tee-Object -FilePath (Join-Path $logs 's3a1_cpu_verilator_build.log') -Append | Select-Object -Last 6 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0) { "BUILD FAIL" | Tee-Object -FilePath $log -Append; exit 1 }
$bin = Join-Path $build ('s3a1_cpu_main_' + $Tag + '.bin')
$hex = Join-Path $build ('s3a1_cpu_main_' + $Tag + '.hex')
$lst = Join-Path $build ('s3a1_cpu_main_' + $Tag + '.lst')
& $nasm -f bin -l $lst -o $bin (Join-Path $root 'sim\tests\s3a1_cpu_main.asm') 2>&1 | Tee-Object -FilePath $log -Append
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
"=== run (tag=$Tag, bin bytes=$($bytes.Length)) ===" | Tee-Object -FilePath $log -Append
& $exe ('+HEX=' + $hex) ('+TEST=s3a1_cpu_' + $Tag) ('+MAXC=' + $MaxC) 2>&1 | ForEach-Object { $_.ToString() } | Tee-Object -FilePath $log -Append | Select-Object -Last 100
$rc = $LASTEXITCODE
"=== end (tag=$Tag) sim_rc=$rc log=$log ===" | Tee-Object -FilePath $log -Append
exit $rc
