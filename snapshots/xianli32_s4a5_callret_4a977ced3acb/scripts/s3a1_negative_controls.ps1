# s3a1_negative_controls.ps1 -- documented red / old-RTL comparison runs (isolated draft).
# (Named without the run_ prefix on purpose: these are expected-RED controls and must not be
#  counted as positive suites by run_regression.ps1.)
# All outputs stay inside this isolated work directory; the baseline RTL is read-only from snapshots.
#   A) bad-TSS-descriptor negative control: reproduces the test-harness encoding bug that made the
#      first version of the new CPU directed test fail; expected result: FAIL / #TS (red).
#   B) new S3a-1 CPU directed TB built against the frozen S2-v2 baseline RTL (no TLB): expected FAIL.
#   C) TLB unit TB built against baseline RTL: expected build/lint failure (xianli32_tlb absent).
param([int]$MaxC = 3000000)
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot '_env_tools.ps1')
Initialize-XianliVerilatorEnv
$verilator = Get-XianliVerilatorBin
$nasm = 'C:\Strawberry\c\bin\nasm.exe'
$build = Join-Path $root 'build'
$logs = Join-Path $root 'logs_s3a1'
$red = Join-Path $logs 'red_evidence'
$neg = Join-Path $build 'neg'
New-Item -ItemType Directory -Force -Path $red, $neg | Out-Null
$baseRtl = 'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_s2_v2_930ea9af\rtl'
$rtl = Join-Path $root 'rtl'

function Convert-BinToHex([string]$bin, [string]$hex) {
  $bytes = [System.IO.File]::ReadAllBytes($bin)
  $lines = New-Object System.Collections.Generic.List[string]
  $lines.Add('@1000')
  for ($i = 0; $i -lt $bytes.Length; $i += 16) {
    $chunk = @()
    for ($j = $i; $j -lt [Math]::Min($i + 16, $bytes.Length); $j++) { $chunk += $bytes[$j].ToString('X2') }
    $lines.Add(($chunk -join ' '))
  }
  [System.IO.File]::WriteAllLines($hex, $lines)
}

# ---- A) bad-TSS-descriptor negative control (test-harness bug reproduction) ----
$src = [System.IO.File]::ReadAllText((Join-Path $root 'sim\tests\s3a1_cpu_main.asm'))
$bad = $src.Replace('dq 0x0000890068000067', 'dq 0x0000890000000067')
if ($bad -eq $src) { Write-Output 'NEG-A: could not construct bad descriptor variant'; exit 2 }
$badAsm = Join-Path $neg 'bad_tss_desc.asm'
[System.IO.File]::WriteAllText($badAsm, $bad)
& $nasm -f bin -o (Join-Path $neg 'bad_tss_desc.bin') $badAsm 2>&1 | Out-Null
Convert-BinToHex (Join-Path $neg 'bad_tss_desc.bin') (Join-Path $neg 'bad_tss_desc.hex')
$logA = Join-Path $red 'neg_bad_tss_descriptor_red.log'
Set-Content -LiteralPath $logA -Value 'NEGATIVE CONTROL A: asm variant with GDT TSS descriptor 0x0000890000000067 (base field mis-encoded; test bug). Expected: RED with #TS at ring3->ring0 exception delivery.' -Encoding utf8
$exeNew = Join-Path $build 'obj_s3a1_cpu_s3a1\xianli32_s3a1_cpu.exe'
& $exeNew ('+HEX=' + (Join-Path $neg 'bad_tss_desc.hex')) '+TEST=neg_bad_tss_desc' ('+MAXC=' + $MaxC) 2>&1 | ForEach-Object { $_.ToString() } | Add-Content -LiteralPath $logA
Write-Output ('NEG-A bad-TSS-descriptor negative control done, log=' + $logA)

# ---- B) S3a-1 CPU directed TB vs frozen S2-v2 baseline RTL ----
$objB = Join-Path $build 'obj_s3a1_cpu_baseline'
$exeB = Join-Path $objB 'xianli32_s3a1_cpu_baseline.exe'
$filesB = @(
  (Join-Path $baseRtl 'xianli32_pkg.sv'), (Join-Path $baseRtl 'xianli32_dec_pkg.sv'),
  (Join-Path $baseRtl 'xianli32_alu.sv'), (Join-Path $baseRtl 'xianli32_decoder.sv'),
  (Join-Path $baseRtl 'xianli32_mem.sv'), (Join-Path $baseRtl 'xianli32_muldiv.sv'),
  (Join-Path $baseRtl 'xianli32_mmu.sv'), (Join-Path $baseRtl 'xianli32_core.sv'),
  (Join-Path $root 'sim\tb_xianli32_s3a1_cpu.sv')
)
$logBbuild = Join-Path $red 'baseline_s2v2_rtl_cpu_tb_build_red.log'
& $verilator --binary --timing -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --top-module tb_xianli32_s3a1_cpu --Mdir $objB -o xianli32_s3a1_cpu_baseline.exe --build-jobs 8 @filesB 2>&1 | Tee-Object -FilePath $logBbuild | Select-Object -Last 3 | ForEach-Object { "$_" }
if ($LASTEXITCODE -eq 0 -and (Test-Path $exeB)) {
  $logB = Join-Path $red 'baseline_s2v2_rtl_cpu_tb_run_red.log'
  Set-Content -LiteralPath $logB -Value 'OLD-RTL COMPARISON B: S3a-1 CPU directed TB + s3a1_cpu_main.asm against frozen S2-v2 baseline RTL (no TLB). Expected: RED.' -Encoding utf8
  & $exeB ('+HEX=' + (Join-Path $build 's3a1_cpu_main_s3a1.hex')) '+TEST=baseline_s2v2_rtl' ('+MAXC=' + $MaxC) 2>&1 | ForEach-Object { $_.ToString() } | Add-Content -LiteralPath $logB
  Write-Output ('NEG-B baseline RTL vs S3a-1 CPU TB done, log=' + $logB)
} else {
  Write-Output ('NEG-B baseline build failed unexpectedly, see ' + $logBbuild)
}

# ---- C) TLB unit TB vs baseline RTL (module absent) ----
$logC = Join-Path $red 'baseline_s2v2_rtl_tlb_unit_build_red.log'
$filesC = @(
  (Join-Path $baseRtl 'xianli32_pkg.sv'), (Join-Path $baseRtl 'xianli32_tlb.sv'),
  (Join-Path $root 'sim\tb_xianli32_tlb.sv')
)
& $verilator --lint-only -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC --top-module tb_xianli32_tlb @filesC 2>&1 | Tee-Object -FilePath $logC | Select-Object -First 6 | ForEach-Object { "$_" }
Write-Output ('NEG-C baseline TLB unit lint done (lint_rc=' + $LASTEXITCODE + '), log=' + $logC)
