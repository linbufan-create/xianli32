# Generate a self-contained Gowin project under build. No USB programming.
param([string]$GowinShell = 'C:\Tools\Gowin_Education\Gowin_V1.9.11.03_Education_x64\IDE\bin\gw_sh.exe',
      [switch]$Sdram, [switch]$Loader)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\prepare_tn20.ps1"
$variant = if ($Sdram) { 'sdram' } else { 'board' }
$top = if ($Sdram) { 'xianli32_tn20_sdram' } else { 'xianli32_tn20' }
if ($Loader) {
  $variant = 'loader'
  $top = 'xianli32_tn20_loader'
}
$out = Join-Path $root ("build\obj_tn20_${variant}_" + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))
Write-Output "Project directory $out"
$rtl = New-Tn20Project -Root $root -OutputDir $out -Sdram:$Sdram -Loader:$Loader
$project = @(
  '<?xml version="1.0" encoding="UTF-8"?>'
  '<!DOCTYPE gowin-fpga-project>'
  '<Project>'
  '  <Template>FPGA</Template>'
  '  <Version>5</Version>'
  '  <Device name="GW2AR-18C" pn="GW2AR-LV18QN88C8/I7">gw2ar18c-000</Device>'
  '  <FileList>'
  foreach ($file in $rtl) { '    <File path="' + $file + '" type="file.verilog" enable="1"/>' }
  '    <File path="src/tn20.cst" type="file.cst" enable="1"/>'
  '    <File path="src/tn20.sdc" type="file.sdc" enable="1"/>'
  '  </FileList>'
  '</Project>'
)
$commands = @(
  "open_project {$($out.Replace('\','/'))/xianli32_tn20.gprj}"
  'set_option -synthesis_tool gowinsynthesis'
  'set_option -verilog_std sysv2017'
  "set_option -top_module $top"
  'set rc [catch {run all} msg]'
  'puts "TN20 build rc=$rc msg=$msg"'
  'exit $rc'
)
Set-Content -LiteralPath "$out\xianli32_tn20.gprj" -Value $project -Encoding ascii
Set-Content -LiteralPath "$out\build.tcl" -Value $commands -Encoding ascii
Push-Location -LiteralPath $out
try {
  & $GowinShell "$out\build.tcl" 2>&1 | Tee-Object -FilePath "$out\build.log"
  $file = "$out\impl\pnr\xianli32_tn20.fs"
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $file)) { throw 'No bitstream' }
  Get-FileHash -LiteralPath $file | Format-List
} finally {
  Pop-Location
}
