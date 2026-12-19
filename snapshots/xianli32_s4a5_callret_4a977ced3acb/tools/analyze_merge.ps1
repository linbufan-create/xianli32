$ErrorActionPreference = 'Stop'
$root = 'C:\Tools\x86_cpu_from_scratch\build\c190_merged_4a_cmp8'
$tools = Join-Path $root 'tools'
$merged = Join-Path $tools 'core_merge_work.sv'
$ours = Join-Path $root 'tools\core_4a_snapshot.sv'
$theirs = 'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_cmp8_e9f38ba5\rtl\xianli32_core.sv'
$base = 'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_final_251c67c5\rtl\xianli32_core.sv'
$git = (Get-Command git -ErrorAction Stop).Source
foreach ($pair in @(@('ours_4a_to_merged', $ours), @('theirs_cmp8_to_merged', $theirs), @('base_final_to_ours_4a', $base))) {
  $name = $pair[0]
  $left = $pair[1]
  if ($name -eq 'base_final_to_ours_4a') {
    $out = & $git diff --no-index --unified=3 -- $left $ours
  } elseif ($name -eq 'ours_4a_to_merged') {
    $out = & $git diff --no-index --unified=3 -- $left $merged
  } else {
    $out = & $git diff --no-index --unified=3 -- $left $merged
  }
  $code = $LASTEXITCODE
  $out | Set-Content -Encoding utf8NoBOM (Join-Path $tools "$name.diff")
  Write-Output "$name diff_exit=$code lines=$($out.Count)"
}
$text = Get-Content -LiteralPath $merged
$markers = @($text | Where-Object { $_ -match '^(<<<<<<<|=======|>>>>>>>)' })
Write-Output "CONFLICT_MARKERS=$($markers.Count)"
$bytes = [System.IO.File]::ReadAllBytes($merged)
$sha = [System.Security.Cryptography.SHA256]::Create()
$hash = ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('X2') }) -join ''
Write-Output "MERGED_SHA256=$hash bytes=$($bytes.Length) lines=$($text.Count)"
