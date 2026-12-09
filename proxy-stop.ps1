$ErrorActionPreference = 'SilentlyContinue'
$DIR = Split-Path -Parent $MyInvocation.MyCommand.Definition
$LOG = Join-Path $DIR 'proxy.log'
function Log($m) {
  $t = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
  "$t $m" | Out-File $LOG -Append -Encoding utf8
  Write-Host "$t $m"
}
Get-Process sing-box -ErrorAction SilentlyContinue | Stop-Process -Force
$k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Set-ItemProperty $k -Name ProxyEnable -Value 0 -Type DWord
Log 'proxy stopped, sysproxy disabled'
