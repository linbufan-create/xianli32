# Self-contained tool discovery for the isolated S2-v2 regression copy.
# Dot-source this file from run scripts. No project-tree assumptions.

function Get-XianliVerilatorBin {
  if ($env:VERILATOR_BIN -and (Test-Path -LiteralPath $env:VERILATOR_BIN)) { return $env:VERILATOR_BIN }
  $cmd = Get-Command verilator_bin.exe -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $cmd = Get-Command verilator_bin -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $cmd = Get-Command verilator -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  foreach ($p in @(
      'C:\msys64\ucrt64\bin\verilator_bin.exe',
      'C:\msys64\mingw64\bin\verilator_bin.exe',
      'C:\msys64\usr\bin\verilator_bin.exe',
      "$env:MINGW_PREFIX\bin\verilator_bin.exe")) {
    if ($p -and (Test-Path -LiteralPath $p)) { return $p }
  }
  throw 'verilator_bin.exe not found on PATH or in known MSYS2 prefixes. Set VERILATOR_BIN.'
}

function Get-XianliVerilatorRoot {
  if ($env:VERILATOR_ROOT -and (Test-Path -LiteralPath $env:VERILATOR_ROOT)) { return $env:VERILATOR_ROOT }
  $bin = Get-XianliVerilatorBin
  $root = Join-Path (Split-Path -Parent (Split-Path -Parent $bin)) 'share\verilator'
  if (Test-Path -LiteralPath $root) { return $root }
  foreach ($p in @('C:\msys64\ucrt64\share\verilator', 'C:\msys64\mingw64\share\verilator')) {
    if (Test-Path -LiteralPath $p) { return $p }
  }
  throw 'VERILATOR_ROOT not found. Set VERILATOR_ROOT.'
}

function Get-XianliNasmBin {
  if ($env:NASM_BIN -and (Test-Path -LiteralPath $env:NASM_BIN)) { return $env:NASM_BIN }
  $cmd = Get-Command nasm.exe -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  foreach ($p in @(
      'C:\Strawberry\c\bin\nasm.exe',
      'C:\msys64\ucrt64\bin\nasm.exe',
      'C:\msys64\mingw64\bin\nasm.exe',
      'C:\Program Files\NASM\nasm.exe')) {
    if (Test-Path -LiteralPath $p) { return $p }
  }
  throw 'nasm.exe not found on PATH or in known locations. Set NASM_BIN.'
}

function Initialize-XianliVerilatorEnv {
  $env:VERILATOR_ROOT = Get-XianliVerilatorRoot
  $env:VERILATOR_BIN = Get-XianliVerilatorBin
}
