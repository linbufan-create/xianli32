# Live hardware only. Specify the port for channel B of the board's USB bridge.
# Run after the TN20 guest has booted. This never invokes a programmer.
param(
  [Parameter(Mandatory = $true)]
  [ValidatePattern('^COM[0-9]+$')]
  [string]$Port
)
$ErrorActionPreference = 'Stop'
$uart = [System.IO.Ports.SerialPort]::new($Port, 38400, 'None', 8, 'One')
$uart.ReadTimeout = 2000
$uart.WriteTimeout = 2000
$uart.NewLine = [string][char]13 + [char]10
try {
  $uart.Open()
  Start-Sleep -Milliseconds 100
  $uart.DiscardInBuffer()
  Write-Output "Testing $Port 38400 8N1"
  for ($n = 0; $n -lt 256; $n++) {
    # An odd stride traverses all byte values with nonconsecutive requests.
    $x = (73 * $n + 65) -band 255
    $expected = 'XIANLI32-TN20 PASS {0:X8}' -f (0x12345678 + $x * 0x10203)
    $uart.Write([byte[]]@($x), 0, 1)
    $actual = $uart.ReadLine()
    if ($actual -cne $expected) {
      throw ('FAIL input={0:X2} expected=[{1}] actual=[{2}]' -f $x, $expected, $actual)
    }
    Write-Output ('ok input={0:X2} received=[{1}]' -f $x, $actual)
  }
  Start-Sleep -Milliseconds 50
  if ($uart.BytesToRead -ne 0) { throw 'FAIL unexpected trailing data' }
  Write-Output 'TN20 SERIAL PASS 256/256'
} finally {
  $uart.Dispose()
}
