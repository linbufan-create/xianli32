# Short, sparse guest sweep using a simulated 8 MiB SDRAM chip.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\prepare_tn20.ps1"
$out = Join-Path $root ('build\obj_tn20_memtest_' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))
$rtl = New-Tn20Project -Root $root -OutputDir $out -Sdram -ShortTest
Invoke-Tn20Simulation -Root $root -OutputDir $out -Top 'tb_xianli32_tn20_sdram' -Sources $rtl
exit 0
