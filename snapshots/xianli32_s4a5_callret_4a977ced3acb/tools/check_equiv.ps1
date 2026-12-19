$ErrorActionPreference = 'Stop'
$root = 'C:\Tools\x86_cpu_from_scratch\build\c190_merged_4a_cmp8'
$tools = Join-Path $root 'tools'
$merged = Join-Path $root 'proj\rtl\xianli32_core.sv'
$ours = Join-Path $tools 'core_4a_snapshot.sv'
$theirs = 'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_cmp8_e9f38ba5\rtl\xianli32_core.sv'
$base = 'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_final_251c67c5\rtl\xianli32_core.sv'
$git = (Get-Command git -ErrorAction Stop).Source

function Get-ChangeSeq([string]$from, [string]$to) {
  $lines = & $git diff --no-index --unified=0 -- $from $to
  $seq = @()
  foreach ($l in $lines) {
    if ($l.StartsWith('+++') || $l.StartsWith('---')) { continue }
    if ($l.StartsWith('+') || $l.StartsWith('-')) { $seq += $l }
  }
  return $seq
}

$lines = @()
# 1) merged core must be cmp8 core plus exactly the 4A changes (base->ours).
$s1 = Get-ChangeSeq $base $ours
$s2 = Get-ChangeSeq $theirs $merged
$eq1 = (($s1 -join "`n") -ceq ($s2 -join "`n"))
$lines += "CHECK_4A_CHANGES_PRESERVED_IN_MERGED eq=$eq1 base_to_4a_lines=$($s1.Count) cmp8_to_merged_lines=$($s2.Count)"
$s1 | Set-Content -Encoding utf8NoBOM (Join-Path $tools 'seq_base_to_4a.txt')
$s2 | Set-Content -Encoding utf8NoBOM (Join-Path $tools 'seq_cmp8_to_merged.txt')
if (-not $eq1) {
  $n = 0
  $max = [Math]::Max($s1.Count, $s2.Count)
  for ($i = 0; $i -lt $max -and $n -lt 24; $i++) {
    $a = if ($i -lt $s1.Count) { $s1[$i] } else { '<EOF>' }
    $b = if ($i -lt $s2.Count) { $s2[$i] } else { '<EOF>' }
    if ($a -cne $b) {
      $lines += "MISMATCH[$i] base_to_4a=<$a> cmp8_to_merged=<$b>"
      $n++
    }
  }
}
# 2) merged core must be 4A core plus exactly the cmp8 changes (final->cmp8).
$s3 = Get-ChangeSeq $base $theirs
$s4 = Get-ChangeSeq $ours $merged
$eq2 = (($s3 -join "`n") -ceq ($s4 -join "`n"))
$lines += "CHECK_CMP8_CHANGES_PRESERVED_IN_MERGED eq=$eq2 final_to_cmp8_lines=$($s3.Count) 4a_to_merged_lines=$($s4.Count)"

$text = Get-Content -LiteralPath $merged
$anchors = @(
  'intr_fault_f', 'intr_bus_fail_f', 'S_IRET', 'cpl_q', 'intr_new_cpl_q', 'intr_esp0_q',
  'sys_base_q', 'iret_ph_q', 'iret_outer_q', 'OP_INT', 'OP_IRET', 'OP_IRETD', 'OP_INT3', 'OP_INTO',
  'OP_CLI', 'OP_STI', 'OP_HLT', 'OP_LGDT', 'OP_IN', 'OP_OUT',
  'mem_wdata_hi_req_q', 'mem_atomic64_write_f', 'seg_xlate_ok8_f', 'WIDTH_64', 'OP_CMPXCHG8B',
  'dmem_req_t', 'wdata_hi_o', 'wdata_hi_i', 'S_MEM_WR'
)
foreach ($a in $anchors) {
  $hits = @()
  for ($i = 0; $i -lt $text.Count; $i++) {
    if ($text[$i].Contains($a)) { $hits += ($i + 1) }
  }
  $lines += "ANCHOR $a count=$($hits.Count) lines=$($hits -join ',')"
}
$lines | Set-Content -Encoding utf8NoBOM (Join-Path $tools 'equivalence.txt')
$lines | ForEach-Object { Write-Output $_ }
if (-not ($eq1 -and $eq2)) { exit 1 }
