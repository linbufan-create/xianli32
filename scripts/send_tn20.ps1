# Upload a trusted flat binary or assemble a NASM source for the XL32 ROM.
param(
  [Parameter(Mandatory)][string]$Port,
  [Parameter(Mandatory)][string]$File,
  [switch]$WaitForHalt,
  [ValidateRange(1,3600)][int]$TimeoutSeconds = 30
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$path = (Resolve-Path -LiteralPath $File).Path
if ([IO.Path]::GetExtension($path) -eq '.asm') {
  $out = Join-Path $root ('build\obj_tn20_upload_' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $out | Out-Null
  & nasm -f bin $path -o "$out\guest.bin" -l "$out\guest.lst"
  if ($LASTEXITCODE -ne 0) { throw 'NASM failed' }
  $path = "$out\guest.bin"
}
$size = (Get-Item -LiteralPath $path).Length
if ($size -lt 1 -or $size -gt 0xe000) { throw 'Expected 1..57344 bytes' }
$data = [IO.File]::ReadAllBytes($path)
if ($data.Length -ne $size) { throw 'Image length changed' }
$crc = 65535
foreach ($b in $data) {
  $crc = $crc -bxor $b
  for ($i = 0; $i -lt 8; $i++) {
    $low = $crc -band 1
    $crc = $crc -shr 1
    if ($low) { $crc = $crc -bxor 0xa001 }
  }
}
[byte[]]$header = 88,76,51,50,($size -band 255),($size -shr 8),($crc -band 255),($crc -shr 8)
$serial = [IO.Ports.SerialPort]::new($Port,38400,'None',8,'One')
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
  $serial.Write($header,0,8)
  Confirm-Tn20Reply 'XL32 SEND'
  $serial.ReadTimeout = 30000
  $serial.Write($data,0,$data.Length)
  Confirm-Tn20Reply 'XL32 RUN'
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
