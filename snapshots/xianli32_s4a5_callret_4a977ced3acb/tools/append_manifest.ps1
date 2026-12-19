$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$report = Join-Path $root 'MERGE_REPORT.md'
$table = Join-Path (Join-Path $root 'tools') 'manifest_table.md'
$marker = '## 附录 A'
$body = [System.IO.File]::ReadAllText($report)
$cut = $body.IndexOf($marker)
if ($cut -lt 0) { throw 'appendix marker missing' }
$prefix = $body.Substring(0, $cut)
$rows = [System.IO.File]::ReadAllText($table)
$final = $prefix + $marker + ": 候选工程逐文件来源与 SHA256`n`n以下由 ``tools\manifest.ps1`` 生成，对应 ``logs\proj_manifest.tsv``；``proj\build`` 是生成目录，不计入交付源清单。`n`n" + $rows
[System.IO.File]::WriteAllText($report, $final, [System.Text.UTF8Encoding]::new($false))
Write-Output ("report_chars=" + $final.Length)
