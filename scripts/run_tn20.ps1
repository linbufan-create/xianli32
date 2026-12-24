# Exercise both real-mode guests through the UART pins. No board needed.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\prepare_tn20.ps1"
$out = Join-Path $root ('build\obj_tn20_sim_' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))
$rtl = New-Tn20Project -Root $root -OutputDir $out
Invoke-Tn20Simulation -Root $root -OutputDir $out -Top 'tb_xianli32_tn20' -Sources $rtl
exit 0
