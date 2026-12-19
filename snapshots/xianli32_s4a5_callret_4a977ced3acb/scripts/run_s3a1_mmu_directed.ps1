# run_s3a1_mmu_directed.ps1 -- build and run the S3a-1 MMU+TLB directed test.
# ASCII only. Outputs: logs_s3a1/s3a1_mmu_build.log, logs_s3a1/s3a1_mmu_directed.log
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot '_env_tools.ps1')
Initialize-XianliVerilatorEnv
$verilator = Get-XianliVerilatorBin
$logs = Join-Path $root 'logs_s3a1'
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$obj = Join-Path $root 'build\obj_s3a1_mmu_directed'
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
New-Item -ItemType Directory -Force -Path $obj | Out-Null
$blog = Join-Path $logs 's3a1_mmu_build.log'
$rlog = Join-Path $logs 's3a1_mmu_directed.log'
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --top-module tb_xianli32_s3a1_mmu --Mdir $obj -o sim_s3a1_mmu.exe --build-jobs 2 `
  (Join-Path $root 'rtl\xianli32_pkg.sv') (Join-Path $root 'rtl\xianli32_tlb.sv') (Join-Path $root 'rtl\xianli32_mmu.sv') (Join-Path $root 'sim\tb_xianli32_s3a1_mmu.sv') *> $blog
if ($LASTEXITCODE -ne 0) { Write-Output 'S3A1 MMU BUILD FAIL'; Get-Content $blog | Select-Object -Last 25; exit 1 }
$exe = Join-Path $obj 'sim_s3a1_mmu.exe'
& $exe *> $rlog
$rc = $LASTEXITCODE
Get-Content $rlog | Select-Object -Last 40
Write-Output ('s3a1 mmu directed rc=' + $rc + ' log=' + $rlog)
exit $rc
