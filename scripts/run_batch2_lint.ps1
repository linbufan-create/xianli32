# run_batch2_lint.ps1 -- Verilator lint for all Xianli-32 RTL after batch 2.
# Private log: build/c190_batch2/lint.log. ASCII only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$build = Join-Path $root 'build'
New-Item -ItemType Directory -Force -Path $build | Out-Null
$log = Join-Path $build 'lint.log'
$lines = New-Object System.Collections.Generic.List[string]
$fail = 0
function Rtl([string]$name) { return (Join-Path $root ('rtl\' + $name)) }
$pkg = Rtl 'xianli32_pkg.sv'
$decpkg = Rtl 'xianli32_dec_pkg.sv'
$alu = Rtl 'xianli32_alu.sv'
$rf = Rtl 'xianli32_regfile.sv'
$dec = Rtl 'xianli32_decoder.sv'
$mem = Rtl 'xianli32_mem.sv'
$muldiv = Rtl 'xianli32_muldiv.sv'
$mmu = Rtl 'xianli32_mmu.sv'
$tlb = Rtl 'xianli32_tlb.sv'
$uart = Rtl 'xianli32_uart16550.sv'
$bootrom = Rtl 'xianli32_boot_rom.sv'
$pic = Rtl 'xianli32_pic8259.sv'
$pit = Rtl 'xianli32_pit8254.sv'
$core = Rtl 'xianli32_core.sv'
$ram = Rtl 'xianli32_bringup_ram.sv'
$soc = Rtl 'xianli32_soc.sv'

function LintOne([string]$name, [string[]]$files) {
  $script:lines.Add("== lint $name ==")
  $out = & $verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module $name @files 2>&1
  $rc = $LASTEXITCODE
  foreach ($o in $out) { $script:lines.Add([string]$o) }
  if ($rc -ne 0) {
    $script:lines.Add("LINT FAIL: $name")
    $script:fail = 1
  } else {
    $script:lines.Add("LINT OK: $name")
  }
}

LintOne 'xianli32_alu' @($pkg, $alu)
LintOne 'xianli32_regfile' @($rf)
LintOne 'xianli32_tlb' @($tlb)
LintOne 'xianli32_core' @($pkg, $decpkg, $alu, $dec, $mem, $muldiv, $mmu, $tlb, $core)
LintOne 'xianli32_uart16550' @($uart)
LintOne 'xianli32_bringup_ram' @($pkg, $ram)
LintOne 'xianli32_boot_rom' @($bootrom)
LintOne 'xianli32_pic8259' @($pic)
LintOne 'xianli32_pit8254' @($pit)
LintOne 'xianli32_soc' @($pkg, $decpkg, $alu, $dec, $mem, $muldiv, $mmu, $tlb, $core, $ram, $uart, $bootrom, $pic, $pit, $soc)

if ($fail -ne 0) { $lines.Add('LINT FAIL') } else { $lines.Add('LINT PASS') }
[System.IO.File]::WriteAllLines($log, $lines)
foreach ($l in $lines) { Write-Output $l }
if ($fail -ne 0) { exit 1 }
exit 0
