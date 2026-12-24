# Build a freestanding i386 image. Emit only the binary path on success.
param([Parameter(Mandatory)][string[]]$Source)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = Join-Path $root 'fpga/tn20_c'
$out = Join-Path $root ('build/obj_tn20_c_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $out | Out-Null
$linker = Get-Command ld.lld -ErrorAction SilentlyContinue
$linkFlags = @()
if ($linker) {
  $ld = $linker.Source
} else {
  $sysroot = & rustc --print sysroot
  if ($LASTEXITCODE) { throw 'Install ld.lld or Rust for Windows x64' }
  $ld = Join-Path $sysroot 'lib/rustlib/x86_64-pc-windows-msvc/bin/rust-lld.exe'
  $linkFlags = @('-flavor','gnu')
  if (!(Test-Path -LiteralPath $ld)) { throw 'Missing ld.lld or rust-lld' }
}
& nasm -f elf32 "$sdk/start.asm" -o "$out/start.o"
if ($LASTEXITCODE) { throw 'Startup assembly failed' }
$objects = @("$out/start.o")
foreach ($file in ($Source + @("$sdk/memory.c"))) {
  $obj = "$out/unit$($objects.Count).o"
  $flags = @('--target=i386-none-elf', '-march=i386', '-std=c11', '-Oz', '-ffreestanding',
             '-msoft-float', '-mno-sse', '-mno-mmx', '-fno-pic', '-fno-pie',
             '-fno-stack-protector', '-fno-unwind-tables', '-fno-asynchronous-unwind-tables',
             '-Wall', '-Wextra')
  if ($file -eq "$sdk/memory.c") { $flags += '-ffunction-sections' }
  & clang @flags -I $sdk -c (Resolve-Path -LiteralPath $file).Path -o $obj
  if ($LASTEXITCODE) { throw "Compilation failed for $file" }
  $objects += $obj
}
& $ld @linkFlags -m elf_i386 --gc-sections -T "$sdk/flat.ld" "-Map=$out/guest.map" -o "$out/guest.elf" @objects
if ($LASTEXITCODE) { throw 'Link failed' }
& objcopy -O binary "$out/guest.elf" "$out/guest.bin"
if ($LASTEXITCODE -or !(Test-Path "$out/guest.bin")) { throw 'Binary conversion failed' }
& objdump -d -Mintel "$out/guest.elf" | Set-Content "$out/guest.lst" -Encoding ascii
if ($LASTEXITCODE) { throw 'Disassembly failed' }
Write-Output "$out/guest.bin"
