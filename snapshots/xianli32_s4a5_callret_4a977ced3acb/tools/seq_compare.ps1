$ErrorActionPreference = 'Stop'
$tools = 'C:\Tools\x86_cpu_from_scratch\build\c190_merged_4a_cmp8\tools'
$a = Get-Content -LiteralPath (Join-Path $tools 'seq_base_to_4a.txt')
$b = Get-Content -LiteralPath (Join-Path $tools 'seq_cmp8_to_merged.txt')
$diff = @(Compare-Object -ReferenceObject $a -DifferenceObject $b -CaseSensitive)
Write-Output "MULTISET_DIFF_COUNT=$($diff.Count)"
$first = -1; $last = -1
for ($i = 0; $i -lt $a.Count; $i++) {
  if ($a[$i] -cne $b[$i]) { if ($first -lt 0) { $first = $i }; $last = $i }
}
Write-Output "INDEX_MISMATCH_FIRST=$first LAST=$last"
Write-Output '--- base_to_4a around mismatch ---'
for ($i = [Math]::Max(0, $first - 4); $i -le [Math]::Min($a.Count - 1, $first + 45); $i++) { Write-Output ("{0}: {1}" -f $i, $a[$i]) }
Write-Output '--- cmp8_to_merged around mismatch ---'
for ($i = [Math]::Max(0, $first - 4); $i -le [Math]::Min($b.Count - 1, $first + 45); $i++) { Write-Output ("{0}: {1}" -f $i, $b[$i]) }
