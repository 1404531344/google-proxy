param([string]$NodeMatch = '台湾')
$ErrorActionPreference = 'SilentlyContinue'
$DIR = Split-Path -Parent $MyInvocation.MyCommand.Definition
& (Join-Path $DIR 'proxy-start.ps1') -Match $NodeMatch *> (Join-Path $DIR 'go_launch.log')

$EXE = "$env:LOCALAPPDATA\Programs\Antigravity\Antigravity.exe"
$PROXY = 'http://127.0.0.1:10808'
Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
$env:HTTP_PROXY  = $PROXY
$env:HTTPS_PROXY = $PROXY
$env:ALL_PROXY   = $PROXY
$env:http_proxy  = $PROXY
$env:https_proxy = $PROXY
$env:all_proxy   = $PROXY
$env:NO_PROXY    = 'localhost,127.0.0.1,::1'
$env:no_proxy    = 'localhost,127.0.0.1,::1'
Start-Process -FilePath $EXE -WorkingDirectory (Split-Path $EXE)
