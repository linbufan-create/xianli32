# Common PowerShell 7 scheduler. Each test has its own pwsh, cwd and log.
# Group by input index when reporting so timing never changes the summary.
function Invoke-XianliRegression {
  param(
    [Parameter(Mandatory)] [System.IO.FileInfo[]]$Scripts,
    [Parameter(Mandatory)] [string]$LogDir,
    [Parameter(Mandatory)] [ValidateRange(1, 64)] [int]$Jobs,
    [string]$Prefix = '',
    [switch]$StrictLint
  )
  $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
  $entries = for ($i = 0; $i -lt $Scripts.Count; $i++) {
    $file = $Scripts[$i]
    [pscustomobject]@{
      Index = $i
      Script = $file.Name
      Path = $file.FullName
      Root = $file.Directory.Parent.FullName
      Log = Join-Path $LogDir ($Prefix + $file.BaseName + '.log')
      Lint = $StrictLint -and ($file.Name -eq 'lint.ps1')
    }
  }
  if (@($entries.Log | Sort-Object -Unique).Count -ne $Scripts.Count) {
    throw 'Duplicate regression log paths. Run each script once per sweep.'
  }
  $results = $entries | ForEach-Object -ThrottleLimit $Jobs -Parallel {
    $job = $_
    $ErrorActionPreference = 'Stop'
    $PSNativeCommandUseErrorActionPreference = $false
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
      # The isolated batch is itself a sweep. Keep it within one outer slot.
      $options = @()
      if ($job.Script -eq 'run_batch1_regression.ps1') { $options = @('-Jobs', '1') }
      $output = @(& $using:pwsh -NoProfile -WorkingDirectory $job.Root -File $job.Path @options 2>&1)
      $rc = $LASTEXITCODE
      $lines = [string[]]@($output | ForEach-Object { $_.ToString() })
      [System.IO.File]::WriteAllLines($job.Log, $lines)
      $pattern = if ($job.Lint) { 'LINT PASS' } else { '(?i)\bPASS\b|LINT PASS' }
      $pass = ($rc -eq 0) -and (($lines -join [Environment]::NewLine) -match $pattern)
    } catch {
      $rc = -1
      $pass = $false
      $lines = @('RUNNER ERROR: ' + $_.Exception.Message)
      [System.IO.File]::WriteAllLines($job.Log, [string[]]$lines)
    }
    [pscustomobject]@{
      Index = $job.Index
      Script = $job.Script
      Rc = $rc
      Status = if ($pass) { 'PASS' } else { 'FAIL' }
      Log = $job.Log
      Seconds = $sw.Elapsed.TotalSeconds
      Tail = @($lines | Select-Object -Last 8)
    }
  }
  if (@($results).Count -ne $Scripts.Count) {
    throw "Incomplete regression: $(@($results).Count) results for $($Scripts.Count) scripts."
  }
  $results | Sort-Object Index
}
