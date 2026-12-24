# Upload a trusted flat binary or assemble a NASM source for the XL32 ROM.
param(
  [Parameter(Mandatory)][string]$Port,
  [Parameter(Mandatory)][string]$File,
  [ValidateSet(38400,562500)][int]$Baud = 562500,
  [switch]$Mode32,
  [switch]$WaitForHalt,
  [ValidateRange(1,3600)][int]$TimeoutSeconds = 30
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$path = (Resolve-Path -LiteralPath $File).Path
if ([IO.Path]::GetExtension($path) -eq '.c') {
  $path = & "$PSScriptRoot/build_tn20_c.ps1" -Source $path
  $Mode32 = $true
} elseif ([IO.Path]::GetExtension($path) -eq '.asm') {
  $out = Join-Path $root ('build\obj_tn20_upload_' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $out | Out-Null
  & nasm -f bin $path -o "$out\guest.bin" -l "$out\guest.lst"
  if ($LASTEXITCODE -ne 0) { throw 'NASM failed' }
  $path = "$out\guest.bin"
}
$size = (Get-Item -LiteralPath $path).Length
$limit = if ($Mode32) { 0x7ee000 } else { 0xe000 }
if ($size -lt 1 -or $size -gt $limit) { throw "Expected 1..$limit bytes for selected mode" }
$data = [IO.File]::ReadAllBytes($path)
if ($data.Length -ne $size) { throw 'Image length changed' }
# Table-driven CRC-16/MODBUS avoids eight interpreted iterations per image byte.
$table = [int[]]::new(256)
for ($i = 0; $i -lt 256; $i++) {
  $v = $i
  for ($j = 0; $j -lt 8; $j++) {
    if ($v -band 1) { $v = ($v -shr 1) -bxor 0xa001 } else { $v = $v -shr 1 }
  }
  $table[$i] = $v
}
$crc = 65535
foreach ($b in $data) {
  $crc = ($crc -shr 8) -bxor $table[($crc -bxor $b) -band 255]
}
[byte[]]$header = if ($Mode32) {
  88,76,51,51,($size -band 255),(($size -shr 8) -band 255),($size -shr 16),0
} else {
  88,76,51,50,($size -band 255),($size -shr 8)
}
$header += [byte[]](($crc -band 255),($crc -shr 8))
$serial = [IO.Ports.SerialPort]::new($Port,$Baud,'None',8,'One')
function Confirm-Tn20Reply([string]$Expected) {
  $reply = $serial.ReadLine().TrimEnd([char]13)
  if ($reply -cne $Expected) { throw "Expected $Expected, got $reply" }
  Write-Output $reply
}
try {
  $serial.ReadTimeout = 10000
  $serial.WriteTimeout = 30000
  $serial.Open()
  $serial.DiscardInBuffer()
  $serial.Write('?')
  Confirm-Tn20Reply 'XL32 READY'
  Write-Output ('Uploading {0} bytes CRC={1:X4}' -f $size,$crc)
  $serial.Write($header,0,$header.Length)
  Confirm-Tn20Reply 'XL32 SEND'
  $transfer = [Diagnostics.Stopwatch]::StartNew()
  # Bound individual writes. Allow time for queued bytes and the SDRAM CRC pass.
  for ($pos = 0; $pos -lt $data.Length; $pos += 16384) {
    $serial.Write($data,$pos,[Math]::Min(16384,$data.Length - $pos))
  }
  $serial.ReadTimeout = 30000 + [int]($size / 10)
  Confirm-Tn20Reply 'XL32 RUN'
  $transfer.Stop()
  Write-Output ('{0} baud, payload through RUN: {1:F3} s ({2:F1} KiB/s)' -f $Baud,
    $transfer.Elapsed.TotalSeconds,($size / 1024 / $transfer.Elapsed.TotalSeconds))
  if ($WaitForHalt) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $line = [Text.StringBuilder]::new()
    while ($true) {
      $left = $TimeoutSeconds * 1000 - $timer.ElapsedMilliseconds
      if ($left -le 0) { throw 'Guest timeout' }
      $serial.ReadTimeout = [int]$left
      $b = $serial.ReadByte()
      if ($b -ne 10) {
        [void]$line.Append([char]$b)
        if ($line.Length -gt 4096) {
          Write-Output $line.ToString(0,4080)
          [void]$line.Remove(0,4080)
        }
        continue
      }
      $reply = $line.ToString().TrimEnd([char]13)
      [void]$line.Clear()
      Write-Output $reply
      if ($reply -cmatch 'XL32 (DONE|FAULT)$') {
        $status = $Matches[1]
        $serial.ReadTimeout = 3000
        Confirm-Tn20Reply 'XL32 READY'
        if ($status -eq 'FAULT') { throw 'Guest fault' }
        break
      }
    }
  }
} finally {
  $serial.Dispose()
}
exit 0
