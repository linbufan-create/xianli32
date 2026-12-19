$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$proj = Join-Path $root 'proj'
$logs = Join-Path $root 'logs'
$pre = Join-Path $logs 'pre_acc1_fix'
New-Item -ItemType Directory -Force -Path $pre | Out-Null
foreach ($n in @('lint.log','batch4a_selftest.log','cmp8_atomic_delay0.log')) {
  $src = Join-Path $logs $n
  if (Test-Path $src) { Copy-Item -Force $src (Join-Path $pre $n) }
}
$jobs = @(
  @{ Name = 'lint'; Script = 'lint.ps1'; Args = @(); Log = 'lint.log' },
  @{ Name = 'batch4a'; Script = 'run_batch4a_selftest.ps1'; Args = @('-Rebuild'); Log = 'batch4a_selftest.log' },
  @{ Name = 'cmp8'; Script = 'run_cmp8_atomic_test.ps1'; Args = @(); Log = 'cmp8_atomic_delay0.log' }
)
foreach ($j in $jobs) {
  $sp = Join-Path $proj ('scripts\' + $j.Script)
  $log = Join-Path $logs $j.Log
  $argList = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$sp) + $j.Args
  $p = Start-Process -FilePath 'pwsh.exe' -ArgumentList $argList -WorkingDirectory $proj -RedirectStandardOutput $log -RedirectStandardError ($log + '.err') -PassThru -WindowStyle Hidden
  [void]$p.WaitForExit()
  Write-Output ("CHECK {0} exit={1} log={2}" -f $j.Name, $p.ExitCode, $log)
  $p.Refresh()
}
