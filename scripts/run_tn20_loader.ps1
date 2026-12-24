# Exercise the loader over simulated UART pins.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\prepare_tn20.ps1"
$out = Join-Path $root ('build\obj_tn20_loader_sim_' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))
$rtl = New-Tn20Project -Root $root -OutputDir $out -Loader
& nasm -f bin "$root/examples/tn20/patch.asm" -o "$out/patch.bin"
if ($LASTEXITCODE -ne 0) { throw 'NASM failed' }
$image = [IO.File]::ReadAllBytes("$out/patch.bin")
if ($image.Length -ne 52) { throw 'Update the test length and golden CRC' }
$image | ForEach-Object { $_.ToString('X2') } | Set-Content "$out/patch.hex" -Encoding ascii
& nasm -f bin "$root/examples/tn20/flat32.asm" -o "$out/flat32.bin"
if ($LASTEXITCODE -ne 0) { throw 'NASM failed' }
$image = [IO.File]::ReadAllBytes("$out/flat32.bin")
if ($image.Length -ne 146) { throw 'Update the flat32 length and golden CRC' }
$image | ForEach-Object { $_.ToString('X2') } | Set-Content "$out/flat32.hex" -Encoding ascii
$guest = & "$PSScriptRoot/build_tn20_c.ps1" -Source "$root/examples/tn20/hello.c"
Copy-Item -LiteralPath $guest -Destination "$out/hello.bin"
$memory = & "$PSScriptRoot/build_tn20_c.ps1" -Source "$root/examples/tn20/memory.c"
Copy-Item -LiteralPath $memory -Destination "$out/memory.bin"
$rtl = @('-DXIANLI32_LOADER_TEST') + $rtl
Invoke-Tn20Simulation -Root $root -OutputDir $out -Top 'tb_xianli32_tn20_sdram' -Sources $rtl
exit 0
