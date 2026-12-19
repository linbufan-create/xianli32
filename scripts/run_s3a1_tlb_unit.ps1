# run_s3a1_tlb_unit.ps1 -- build and run the S3a-1 xianli32_tlb unit test.
# ASCII only. Outputs: logs_s3a1/tlb_unit_build.log, logs_s3a1/tlb_unit.log
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot '_env_tools.ps1')
Initialize-XianliVerilatorEnv
$verilator = Get-XianliVerilatorBin
$logs = Join-Path $root 'logs_s3a1'
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$obj = Join-Path $root 'build\obj_s3a1_tlb_unit'
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
New-Item -ItemType Directory -Force -Path $obj | Out-Null
$blog = Join-Path $logs 'tlb_unit_build.log'
$rlog = Join-Path $logs 'tlb_unit.log'
& $verilator --binary --timing -Wall --top-module tb_xianli32_tlb --Mdir $obj -o sim_tlb.exe --build-jobs 2 `
  (Join-Path $root 'rtl\xianli32_tlb.sv') (Join-Path $root 'sim\tb_xianli32_tlb.sv') *> $blog
if ($LASTEXITCODE -ne 0) { Write-Output 'TLB UNIT BUILD FAIL'; Get-Content $blog | Select-Object -Last 20; exit 1 }
$exe = Join-Path $obj 'sim_tlb.exe'
& $exe *> $rlog
$rc = $LASTEXITCODE
Get-Content $rlog | Select-Object -Last 12
Write-Output ('tlb unit rc=' + $rc + ' log=' + $rlog)
exit $rc
