# Temporary helper: insert rtl/xianli32_mmu.sv after rtl/xianli32_muldiv.sv in compile lists.
$ErrorActionPreference = 'Stop'
$sdir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
$skip = @('lint.ps1', 'run_muldiv_test.ps1', 'run_batch2_lint.ps1')
$pat = '^(\s*)\(Join-Path \$root ''rtl\\xianli32_muldiv\.sv''\),(\r?)$'
foreach ($f in Get-ChildItem -Path $sdir -Filter '*.ps1') {
  if ($skip -contains $f.Name) { continue }
  $text = [System.IO.File]::ReadAllText($f.FullName)
  $m = [regex]::Match($text, '(?m)' + $pat)
  if (-not $m.Success) { Write-Output ('no match: ' + $f.Name); continue }
  if ($text -match 'xianli32_mmu\.sv') { Write-Output ('already: ' + $f.Name); continue }
  $nl = if ($m.Groups[2].Value -eq "`r") { "`r`n" } else { "`n" }
  $ins = $m.Groups[1].Value + "(Join-Path `$root 'rtl\xianli32_mmu.sv')," + $m.Groups[2].Value
  $new = $text.Substring(0, $m.Index) + $m.Value + $nl + $ins + $text.Substring($m.Index + $m.Length)
  [System.IO.File]::WriteAllText($f.FullName, $new)
  Write-Output ('patched: ' + $f.Name)
}
