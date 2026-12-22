# run_pipeline_test.ps1 -- compare serial and overlapped cores under stalls.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot '_env_tools.ps1')
Initialize-XianliVerilatorEnv
$build = Join-Path $root 'build'
$obj = Join-Path $build 'obj_pipeline'
if (Test-Path -LiteralPath $obj) {
  $resolved = (Resolve-Path -LiteralPath $obj).Path
  if ($resolved -ne $obj -or (Get-Item -LiteralPath $obj).LinkType) {
    throw "Unexpected object directory: $obj"
  }
  Remove-Item -LiteralPath $obj -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $obj | Out-Null
$files = foreach ($name in 'pkg','dec_pkg','alu','decoder','mem','muldiv','mmu','tlb','core') {
  Join-Path $root "rtl\xianli32_$name.sv"
}
$files += Join-Path $root 'sim\tb_xianli32_pipeline.sv'
$exe = Join-Path $obj 'xianli32_pipeline.exe'
$flags = @('--binary','--timing','--build-jobs','2','-Wall','-Wno-DECLFILENAME',
           '-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY','-Wno-UNUSEDSIGNAL',
           '-CFLAGS','-D_GLIBCXX_USE_CXX11_ABI=0','-LDFLAGS','-D_GLIBCXX_USE_CXX11_ABI=0')
& $env:VERILATOR_BIN @flags --top-module tb_xianli32_pipeline --Mdir $obj -o xianli32_pipeline.exe @files
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exe)) {
  Write-Output 'PIPELINE BUILD FAIL'
  exit 1
}
& $exe
exit $LASTEXITCODE
