# Out-of-context mapping only. No board pins, timing constraints or programming.
param([ValidateSet('gw2a','xc7','cyclonev','all')][string]$Family = 'all',
      [string]$Suite = 'C:\Tools\oss-cad-suite')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (Test-Path "$Suite/bin/yosys.exe") { $env:PATH = "$Suite/bin;$Suite/lib;$env:PATH" }
$flows = [ordered]@{
  gw2a = 'synth_gowin -family gw2a -noiopads'
  xc7 = 'synth_xilinx -family xc7 -noiopad'
  cyclonev = 'synth_intel_alm -family cyclonev -noiopad'
}
$out = Join-Path $root ('build/obj_platform_map_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $out | Out-Null
Push-Location $root
try {
  Write-Output "Reports $out"
  & yosys -V
  if ($LASTEXITCODE) { throw 'Yosys unavailable' }
  $read = 'read_slang --top xianli32_platform -f fpga/common/platform.f'
  foreach ($target in $flows.Keys) {
    if ($Family -ne 'all' -and $Family -ne $target) { continue }
    $cmd = "$read; $($flows[$target]) -top xianli32_platform; check -assert; stat"
    & yosys -Q -l "$out/$target.log" -p $cmd 2>&1 | Select-Object -Last 14
    if ($LASTEXITCODE) { throw "Mapping failed for $target" }
    Write-Output "Mapped $target"
  }
} finally {
  Pop-Location
}
exit 0
