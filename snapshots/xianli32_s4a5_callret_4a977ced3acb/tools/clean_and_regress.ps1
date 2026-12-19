$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$proj = Join-Path $root 'proj'
$build = Join-Path $proj 'build'
$expected = 'C:\Tools\x86_cpu_from_scratch\build\c190_merged_4a_cmp8\proj\build'
if ($build -ne $expected) { throw ('unexpected build path ' + $build) }
if (Test-Path -LiteralPath $build) { Remove-Item -LiteralPath $build -Recurse -Force }
Write-Output ('CLEAN_BUILD_DIR=' + $build + ' exists=' + (Test-Path -LiteralPath $build))
$script = Join-Path $proj 'scripts\run_regression.ps1'
$log = Join-Path $root 'logs\regression_console.log'
$err = Join-Path $root 'logs\regression_console.err.log'
$p = Start-Process -FilePath 'pwsh.exe' -ArgumentList @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$script) -WorkingDirectory $proj -RedirectStandardOutput $log -RedirectStandardError $err -PassThru -WindowStyle Hidden
[void]$p.WaitForExit()
$p.Refresh()
Write-Output ('REGRESSION_EXIT=' + $p.ExitCode)
