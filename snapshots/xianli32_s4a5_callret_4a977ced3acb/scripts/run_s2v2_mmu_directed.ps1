param(
  [string]$RtlDir = 'rtl',
  [string]$Tag = 'new',
  [string]$LogFile = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
. (Join-Path $PSScriptRoot '_env_tools.ps1')
Initialize-XianliVerilatorEnv
$verilator = Get-XianliVerilatorBin
if (-not $LogFile) { $LogFile = Join-Path $root "build\s2v2_mmu_$Tag.log" }
$obj = Join-Path $root "build\obj_s2v2_mmu_$Tag"
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $LogFile) | Out-Null
Set-Content -LiteralPath $LogFile -Value "S2-v2 directed MMU TB tag=$Tag rtl=$RtlDir verilator=$verilator" -Encoding utf8
"=== build ($Tag) rtl=$RtlDir ===" | Tee-Object -FilePath $LogFile -Append
& $verilator --binary --timing -j 8 --top-module tb_xianli32_mmu_s2v2 -Mdir $obj -o sim_mmu.exe `
  -Wno-fatal -Wno-MULTITOP `
  (Join-Path $root "$RtlDir\xianli32_pkg.sv") `
  (Join-Path $root "$RtlDir\xianli32_mmu.sv") `
  (Join-Path $root "$RtlDir\xianli32_tlb.sv") `
  (Join-Path $root 'sim\tb_xianli32_mmu_s2v2.sv') 2>&1 | Tee-Object -FilePath $LogFile -Append | ForEach-Object { "$_" }
$rc = $LASTEXITCODE
if ($rc -ne 0) { "BUILD_FAILED rc=$rc" | Tee-Object -FilePath $LogFile -Append; exit $rc }
"=== run ($Tag) ===" | Tee-Object -FilePath $LogFile -Append
$exe = Join-Path $obj 'sim_mmu.exe'
& $exe 2>&1 | Tee-Object -FilePath $LogFile -Append | ForEach-Object { "$_" }
$simrc = $LASTEXITCODE
"=== end ($Tag) sim_rc=$simrc log=$LogFile ===" | Tee-Object -FilePath $LogFile -Append
exit $simrc
