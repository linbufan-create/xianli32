# The Tang firmware is a compatibility fixture, not a platform RTL dependency.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\prepare_tn20.ps1"
$out = Join-Path $root ('build/obj_platform_sim_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $out | Out-Null
Write-Output "Simulation $out"
& nasm -f bin "$root/fpga/tang_nano_20k/loader.asm" -o "$out/rom.bin"
if ($LASTEXITCODE -or (Get-Item "$out/rom.bin").Length -ne 65536) { throw 'Bad ROM' }
& nasm -f bin "$root/examples/tn20/flat32.asm" -o "$out/flat32.bin"
if ($LASTEXITCODE -or (Get-Item "$out/flat32.bin").Length -ne 146) { throw 'Bad guest' }
$rtl = Get-Content "$root/fpga/common/platform.f" | ForEach-Object {
  Copy-Item -LiteralPath (Join-Path $root $_) -Destination $out
  Split-Path -Leaf $_
}
Invoke-Tn20Simulation -Root $root -OutputDir $out -Top 'tb_xianli32_platform' -Sources $rtl
exit 0
