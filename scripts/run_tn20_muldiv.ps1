# Differential test of the FPGA multiplier/divider against the released RTL.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\prepare_tn20.ps1"
$out = Join-Path $root ('build\obj_tn20_muldiv_' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))
New-Item -ItemType Directory -Path $out | Out-Null
$rtl = @("$root\rtl\xianli32_muldiv.sv", "$root\fpga\rtl\xianli32_muldiv_iter.sv")
Invoke-Tn20Simulation -Root $root -OutputDir $out -Top 'tb_xianli32_muldiv_iter' -Sources $rtl
exit 0
