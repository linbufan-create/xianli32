# run_smoke.ps1 -- build and run the M0 Verilator smoke test. ASCII only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verilator = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$env:PATH = 'C:\msys64\ucrt64\bin;C:\msys64\usr\bin;' + $env:PATH
$env:VERILATOR_ROOT = 'C:\msys64\ucrt64\share\verilator'
$obj = Join-Path $root 'build\obj_xianli32_smoke'
if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
New-Item -ItemType Directory -Force -Path $obj | Out-Null

$src = @(
  (Join-Path $root 'rtl\xianli32_pkg.sv'),
  (Join-Path $root 'rtl\xianli32_alu.sv'),
  (Join-Path $root 'rtl\xianli32_regfile.sv'),
  (Join-Path $root 'sim\tb_xianli32_smoke.sv')
)

# The MSYS2 ucrt64 g++ 16.2 here only links against the pre-C++11 std::string
# ABI (plain g++ fails on std::string move construction), so force the old
# ABI for both compilation and linking of the Verilator model.
& $verilator --binary --timing -j 0 -Wall -Wno-DECLFILENAME -Wno-UNUSEDPARAM `
  -CFLAGS '-D_GLIBCXX_USE_CXX11_ABI=0' -LDFLAGS '-D_GLIBCXX_USE_CXX11_ABI=0' `
  --top-module tb_xianli32_smoke -Mdir $obj @src
if ($LASTEXITCODE -ne 0) { Write-Output 'SMOKE BUILD FAIL'; exit 1 }

$exe = Join-Path $obj 'Vtb_xianli32_smoke.exe'
if (-not (Test-Path $exe)) { Write-Output 'SMOKE EXE MISSING'; exit 1 }
& $exe
exit $LASTEXITCODE
