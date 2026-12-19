$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path $root 'tools\core_merge_work.sv'
$final = Join-Path $root 'proj\rtl\xianli32_core.sv'
$pre = Get-FileHash -Algorithm SHA256 $work
$post = Get-FileHash -Algorithm SHA256 $final
Write-Output ("PRE_ACC1_FIX_CORE_SHA256={0}" -f $pre.Hash)
Write-Output ("POST_ACC1_FIX_CORE_SHA256={0}" -f $post.Hash)
$diff = Join-Path $root 'tools\acc1_fix.diff'
& git -C $root diff --no-index --unified=6 -- $work $final 2>$null | Set-Content -Encoding utf8 $diff
Write-Output ("DIFF_LINES={0}" -f @(Get-Content $diff).Count)
Get-Content $diff | Select-Object -First 40 | ForEach-Object { Write-Output $_ }
