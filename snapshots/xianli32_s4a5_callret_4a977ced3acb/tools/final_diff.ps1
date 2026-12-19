$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$git = (Get-Command git -ErrorAction Stop).Source
$ours = Join-Path $root 'tools\core_4a_snapshot.sv'
$final = Join-Path $root 'proj\rtl\xianli32_core.sv'
$outFile = Join-Path $root 'tools\final_4a_to_final.diff'
$out = & $git diff --no-index --unified=3 -- $ours $final
$code = $LASTEXITCODE
[System.IO.File]::WriteAllLines($outFile, [string[]]$out)
Write-Output ("final_4a_to_final diff_exit=$code lines=" + $out.Count)
$added = @($out | Where-Object { $_ -match '^\+' -and $_ -notmatch '^\+\+\+' })
$removed = @($out | Where-Object { $_ -match '^-' -and $_ -notmatch '^---' })
Write-Output ("ADDED_LINES=" + $added.Count + " REMOVED_LINES=" + $removed.Count)
$files = @(
  'rtl\xianli32_core.sv', 'rtl\xianli32_pkg.sv', 'rtl\xianli32_mem.sv', 'rtl\xianli32_bringup_ram.sv',
  'sim\tb_xianli32_cmp8_atomic.sv', 'sim\tb_xianli32_bringup_ram_atomic.sv', 'sim\tb_xianli32_batch2_selftest.sv',
  'sim\tb_xianli32_batch4a.sv', 'sim\tests\batch4a_ring3.asm', 'sim\tests\batch4a_tss.asm',
  'scripts\run_batch4a_selftest.ps1', 'scripts\run_batch1_regression.ps1', 'scripts\run_regression.ps1',
  'scripts\run_cmp8_atomic_test.ps1', 'scripts\run_bringup_ram_atomic_test.ps1'
)
foreach ($r in $files) {
  $p = Join-Path $root ('proj\' + $r)
  Write-Output ("{0}  {1}" -f (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash, $r)
}
