# List any processes still referencing the isolated merged workspace
$all = Get-CimInstance Win32_Process
$hits = $all | Where-Object { ($_.CommandLine -like '*c190_merged_4a_cmp8*' -or $_.CommandLine -like '*regress_run_final*') -and $_.Name -ne 'powershell.exe' -and $_.Name -ne 'pwsh.exe' }
foreach ($h in $hits) {
  Write-Output ("{0} {1} {2}" -f $h.ProcessId, $h.Name, $h.CommandLine)
}
Write-Output ("LEFTOVER_COUNT={0}" -f @($hits).Count)
