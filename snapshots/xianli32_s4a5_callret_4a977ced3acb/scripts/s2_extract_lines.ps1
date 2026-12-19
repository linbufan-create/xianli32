param(
    [Parameter(Mandatory=$true)][string]$Path,
    [string]$Match = '^TR ',
    [int]$Skip = 0,
    [int]$First = 40,
    [int]$Cut = 170
)
$sel = Get-Content -LiteralPath $Path | Where-Object { $_ -match $Match } | Select-Object -Skip $Skip -First $First
foreach ($l in $sel) {
    if ($l.Length -gt $Cut) { $l.Substring(0, $Cut) } else { $l }
}
