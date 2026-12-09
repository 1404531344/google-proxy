param([string]$NodeMatch = '')
$ErrorActionPreference = 'SilentlyContinue'
$DIR = Split-Path -Parent $MyInvocation.MyCommand.Definition
$EXE = "$env:LOCALAPPDATA\Programs\Antigravity\Antigravity.exe"
$PROXY = 'http://127.0.0.1:10808'

# DSH / Electron-as-node environments inject this; it turns the Electron app into plain node.exe
Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue

# language_server.exe is a Go binary: it ignores the WinINET system proxy and only reads
# HTTP_PROXY / HTTPS_PROXY / ALL_PROXY from the environment. Without these, its Google API
# calls (play.googleapis.com, cloudcode-pa, generativelanguage) go direct and time out.
$env:HTTP_PROXY  = $PROXY
$env:HTTPS_PROXY = $PROXY
$env:ALL_PROXY   = $PROXY
$env:http_proxy  = $PROXY
$env:https_proxy = $PROXY
$env:all_proxy   = $PROXY
$env:NO_PROXY    = 'localhost,127.0.0.1,::1'
$env:no_proxy    = 'localhost,127.0.0.1,::1'

if (-not (Test-Path $EXE)) { Write-Host "ERR not installed: $EXE"; exit 1 }

$sb = Get-Process sing-box -ErrorAction SilentlyContinue
if ($NodeMatch -or -not $sb) {
  if ($NodeMatch) { & (Join-Path $DIR 'proxy-start.ps1') -Match $NodeMatch }
  else { & (Join-Path $DIR 'proxy-start.ps1') }
}

Start-Process -FilePath $EXE -WorkingDirectory (Split-Path $EXE)
Write-Host "Antigravity launched with proxy $PROXY"
