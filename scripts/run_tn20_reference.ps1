# Cross-check the TN20 guest using the released CPU and SoC, not the board CPU.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\prepare_tn20.ps1"
$out = Join-Path $root ('build\obj_tn20_ref_' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))
$null = New-Tn20Project -Root $root -OutputDir $out
$rtl = @('-DXIANLI32_TN20_REF')
foreach ($module in 'pkg', 'dec_pkg', 'alu', 'regfile', 'decoder', 'muldiv',
         'mem', 'tlb', 'mmu', 'core', 'bringup_ram', 'pic8259', 'pit8254', 'uart16550', 'soc') {
  $file = "xianli32_$module.sv"
  if (-not (Test-Path -LiteralPath "$out\src\$file")) {
    Copy-Item -LiteralPath "$root\rtl\$file" -Destination "$out\src"
  }
  $rtl += "src/$file"
}
$rtl += 'src/xianli32_tn20_rom.sv'
$top = 'tb_xianli32_tn20_reference'
Invoke-Tn20Simulation -Root $root -OutputDir $out -Top $top -Sources $rtl
exit 0
