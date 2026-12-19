$ErrorActionPreference = 'Stop'
$root = 'C:\Tools\x86_cpu_from_scratch\build\c190_merged_4a_cmp8'
$tools = Join-Path $root 'tools'
$proj = Join-Path $root 'proj'
$base = 'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_final_251c67c5\rtl\xianli32_core.sv'
$work = Join-Path $tools 'core_merge_work.sv'
$theirs = 'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_cmp8_e9f38ba5\rtl\xianli32_core.sv'
$git = (Get-Command git -ErrorAction Stop).Source
& $git merge-file -L batch4a -L final -L cmp8 $work $base $theirs
$code = $LASTEXITCODE
Write-Output "MERGE_EXIT=$code"
if ($code -ne 0) {
  Write-Output 'MERGE NOT CLEAN; conflict markers left in tools\core_merge_work.sv; proj core remains 4A snapshot bytes.'
  exit 1
}
Copy-Item -LiteralPath $work -Destination (Join-Path $proj 'rtl\xianli32_core.sv') -Force
Write-Output 'CLEAN MERGE COPIED TO PROJ'
