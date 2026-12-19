# verify_snapshot_manifest.ps1 -- read-only all-files manifest hash for frozen snapshots.
# Format: for EVERY regular file recursively under -Snapshot (no exclusions):
#   lowercase sha256 + two ASCII spaces + relative path with '/' separators + LF.
# Lines are sorted ordinal (System.StringComparer.Ordinal, UTF-16 code units).
# Text is UTF-8 without BOM; hash is SHA-256 over the exact manifest bytes.
# This optional design-side integrity record is separate from a package's own SHA256SUMS.
param([Parameter(Mandatory=$true)][string]$Snapshot)
$ErrorActionPreference = 'Stop'
$root = [System.IO.Path]::GetFullPath($Snapshot).TrimEnd('\')
if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw ('not a directory: ' + $root) }
$files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force)
$lines = New-Object 'System.Collections.Generic.List[string]'
foreach ($f in $files) {
  $rel = $f.FullName.Substring($root.Length + 1).Replace('\', '/')
  $h = (Get-FileHash -Algorithm SHA256 -LiteralPath $f.FullName).Hash.ToLowerInvariant()
  $lines.Add($h + '  ' + $rel)
}
$lines.Sort([System.StringComparer]::Ordinal)
$utf8 = New-Object System.Text.UTF8Encoding($false)
$text = ($lines -join "`n") + "`n"
$sha = [System.Security.Cryptography.SHA256]::Create()
$mh = ($sha.ComputeHash($utf8.GetBytes($text)) | ForEach-Object { $_.ToString('x2') }) -join ''
Write-Output ('snapshot=' + $root)
Write-Output ('all_files_count=' + $files.Count)
Write-Output ('manifest_format=lowercase-sha256 two-spaces relative-posix-path LF; UTF-8 no BOM; System.StringComparer.Ordinal sort; no exclusions')
Write-Output ('all_files_manifest_sha256=' + $mh)
