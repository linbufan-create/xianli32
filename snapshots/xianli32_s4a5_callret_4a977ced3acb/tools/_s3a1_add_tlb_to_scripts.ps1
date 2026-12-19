# _s3a1_add_tlb_to_scripts.ps1 -- idempotently add rtl/xianli32_tlb.sv to every
# compile/lint list in this isolated work tree's scripts directory. ASCII only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$scripts = Join-Path $root 'scripts'
$changed = 0
$utf8 = New-Object System.Text.UTF8Encoding($false)
$pat1 = '(?m)^([ \t]*)(\(Join-Path \$root ''rtl\\xianli32_mmu\.sv''\),)[ \t]*\r?$'
$rep1 = { param($m) $m.Groups[1].Value + $m.Groups[2].Value + "`n" + $m.Groups[1].Value + "(Join-Path `$root 'rtl\xianli32_tlb.sv')," }
$pat2 = '(?m)^([ \t]*)(\(Join-Path \$root "\$RtlDir\\xianli32_mmu\.sv"\) `)[ \t]*\r?$'
$rep2 = { param($m) $m.Groups[1].Value + $m.Groups[2].Value + "`n" + $m.Groups[1].Value + '(Join-Path $root "$RtlDir\xianli32_tlb.sv") `' }
$pat3 = '(?m)^([ \t]*)(\(Pick-Rtl ''xianli32_mmu\.sv''\),)[ \t]*\r?$'
$rep3 = { param($m) $m.Groups[1].Value + $m.Groups[2].Value + "`n" + $m.Groups[1].Value + "(Pick-Rtl 'xianli32_tlb.sv')," }
Get-ChildItem -LiteralPath $scripts -Filter '*.ps1' -File | ForEach-Object {
  $p = $_.FullName
  $t = [System.IO.File]::ReadAllText($p)
  if ($t.Contains('xianli32_tlb.sv')) { return }
  $orig = $t
  $t = [regex]::Replace($t, $pat1, $rep1)
  $t = [regex]::Replace($t, $pat2, $rep2)
  $t = [regex]::Replace($t, $pat3, $rep3)
  if ($_.Name -eq 'lint.ps1') {
    $t = $t.Replace("`$mmu  = Join-Path `$root 'rtl\xianli32_mmu.sv'", "`$mmu  = Join-Path `$root 'rtl\xianli32_mmu.sv'`n`$tlb  = Join-Path `$root 'rtl\xianli32_tlb.sv'")
    $t = $t.Replace('$muldiv $mmu $core', '$muldiv $mmu $tlb $core')
    $t = $t.Replace("Write-Output '== lint xianli32_core =='", "Write-Output '== lint xianli32_tlb =='`n& `$verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module xianli32_tlb `$tlb`nif (`$LASTEXITCODE -ne 0) { `$fail = 1 }`n`nWrite-Output '== lint xianli32_core =='")
  }
  if ($_.Name -eq 'run_batch2_lint.ps1') {
    $t = $t.Replace("`$mmu = Rtl 'xianli32_mmu.sv'", "`$mmu = Rtl 'xianli32_mmu.sv'`n`$tlb = Rtl 'xianli32_tlb.sv'")
    $t = $t.Replace('$muldiv, $mmu, $core', '$muldiv, $mmu, $tlb, $core')
    $t = $t.Replace("LintOne 'xianli32_core'", "LintOne 'xianli32_tlb' @(`$tlb)`nLintOne 'xianli32_core'")
  }
  if ($t -ne $orig) {
    [System.IO.File]::WriteAllText($p, $t, $utf8)
    Write-Output ("updated " + $_.Name)
    $changed++
  } else {
    Write-Output ("WARN no pattern matched " + $_.Name)
  }
}
Write-Output ("scripts updated: " + $changed)
