# lint.ps1 -- Verilator lint for the Xianli-32 RTL. ASCII only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
# Use verilator_bin.exe directly: the MSYS2 perl wrapper resolves its root
# as /ucrt64 (not visible to the Windows exe) and fails to find its includes.
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$pkg = Join-Path $root 'rtl\xianli32_pkg.sv'
$decpkg = Join-Path $root 'rtl\xianli32_dec_pkg.sv'
$alu = Join-Path $root 'rtl\xianli32_alu.sv'
$rf  = Join-Path $root 'rtl\xianli32_regfile.sv'
$dec = Join-Path $root 'rtl\xianli32_decoder.sv'
$mem = Join-Path $root 'rtl\xianli32_mem.sv'
$muldiv = Join-Path $root 'rtl\xianli32_muldiv.sv'
$uart = Join-Path $root 'rtl\xianli32_uart16550.sv'
$bootrom = Join-Path $root 'rtl\xianli32_boot_rom.sv'
$pic = Join-Path $root 'rtl\xianli32_pic8259.sv'
$pit = Join-Path $root 'rtl\xianli32_pit8254.sv'
$core = Join-Path $root 'rtl\xianli32_core.sv'
$mmu  = Join-Path $root 'rtl\xianli32_mmu.sv'
$tlb  = Join-Path $root 'rtl\xianli32_tlb.sv'
$ram = Join-Path $root 'rtl\xianli32_bringup_ram.sv'
$soc = Join-Path $root 'rtl\xianli32_soc.sv'
$fail = 0

Write-Output '== lint xianli32_alu =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_alu $pkg $alu
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_regfile =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_regfile $rf
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_tlb =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_tlb $tlb
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_core =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_core $pkg $decpkg $alu $dec $mem $muldiv $mmu $tlb $core
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_uart16550 =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_uart16550 $uart
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_bringup_ram =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_bringup_ram $pkg $ram
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_boot_rom =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_boot_rom $bootrom
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_pic8259 =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_pic8259 $pic
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_pit8254 =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_pit8254 $pit
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_soc =='
& $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_soc $pkg $decpkg $alu $dec $mem $muldiv $mmu $tlb $core $ram $uart $bootrom $pic $pit $soc
if ($LASTEXITCODE -ne 0) { $fail = 1 }

Write-Output '== lint xianli32_tn20 =='
. "$PSScriptRoot\prepare_tn20.ps1"
$out = Join-Path $root ('build\obj_tn20_lint_' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))
$tn20 = New-Tn20Project -Root $root -OutputDir $out
Push-Location -LiteralPath $out
try {
  & $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_tn20 @tn20
  if ($LASTEXITCODE -ne 0) { $fail = 1 }
} finally {
  Pop-Location
}

Write-Output '== lint xianli32_tn20_sdram =='
$out = Join-Path $root ('build\obj_tn20_sd_lint_' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))
$sdram = New-Tn20Project -Root $root -OutputDir $out -Sdram
Push-Location -LiteralPath $out
try {
  & $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_tn20_sdram @sdram
  if ($LASTEXITCODE -ne 0) { $fail = 1 }
} finally {
  Pop-Location
}

Write-Output '== lint xianli32_tn20_loader =='
$out = Join-Path $root ('build\obj_tn20_loader_lint_' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))
$sdram = New-Tn20Project -Root $root -OutputDir $out -Loader
Push-Location -LiteralPath $out
try {
  & $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_tn20_loader @sdram
  if ($LASTEXITCODE -ne 0) { $fail = 1 }
} finally {
  Pop-Location
}

Write-Output '== lint xianli32_platform =='
Push-Location -LiteralPath $root
try {
  & $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_platform -f fpga/common/platform.f
  if ($LASTEXITCODE -ne 0) { $fail = 1 }
} finally {
  Pop-Location
}

if ($fail -ne 0) { Write-Output 'LINT FAIL'; exit 1 }
Write-Output 'LINT PASS'
exit 0
