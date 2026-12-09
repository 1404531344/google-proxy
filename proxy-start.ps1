param([switch]$NoSysProxy, [string]$Match = '')
$ErrorActionPreference = 'SilentlyContinue'
$DIR = Split-Path -Parent $MyInvocation.MyCommand.Definition
. (Join-Path $DIR 'lib\Common.ps1')
$SB  = Find-SingBox $DIR
if (-not $SB) { Log "ERR sing-box 未找到：把 sing-box.exe 放到 $DIR 或设环境变量 SINGBOX_PATH"; exit 1 }
$LOG = Join-Path $DIR 'proxy.log'
$CFG = Join-Path $DIR 'proxy_run.json'
$PORT = 10808

function Log($m) {
  $t = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
  "$t $m" | Out-File $LOG -Append -Encoding utf8
  Write-Host "$t $m"
}

if (-not (Test-Path $SB)) { Log "ERR sing-box not found: $SB"; exit 1 }
$nodes = Get-Content (Join-Path $DIR 'nodes_all.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $nodes) { Log 'ERR no nodes'; exit 1 }
if ($Match) {
  $filtered = @($nodes | Where-Object { $_.label -match $Match })
  if ($filtered.Count -eq 0) { Log "ERR no node matches '$Match'"; exit 1 }
  Log "filter '$Match' -> $($filtered.Count) node(s)"
  $nodes = $filtered
}

Get-Process sing-box -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Milliseconds 400

$ok = $false
foreach ($n in $nodes) {
  $ob = [ordered]@{}
  foreach ($p in $n.PSObject.Properties) { if ($p.Name -notin @('label','lat','disp','tag')) { $ob[$p.Name] = $p.Value } }
  $ob['tag'] = 'proxy'
  $sbCfg = [ordered]@{
    log       = @{ level = 'warn' }
    inbounds  = @(@{ type = 'mixed'; tag = 'in'; listen = '127.0.0.1'; listen_port = $PORT })
    outbounds = @($ob, @{ type = 'direct'; tag = 'direct' })
    route     = @{ final = 'proxy' }
  }
  $json = $sbCfg | ConvertTo-Json -Depth 10
  [IO.File]::WriteAllText($CFG, $json, (New-Object System.Text.UTF8Encoding($false)))
  $p = Start-Process -FilePath $SB -ArgumentList @('run', '-c', $CFG) -PassThru -WindowStyle Hidden -RedirectStandardError (Join-Path $DIR 'sb_err.txt')
  Start-Sleep -Milliseconds 1600
  if ($p.HasExited) { Log "SKIP $($n.label) ($($n.type) $($n.server):$($n.server_port)) exited $($p.ExitCode)"; continue }
  $code = (& curl.exe -s -o NUL -w '%{http_code}' --socks5-hostname "127.0.0.1:$PORT" -m 8 'https://www.google.com/generate_204' 2>$null)
  if ("$code" -eq '204') {
    $ip = (& curl.exe -s --socks5-hostname "127.0.0.1:$PORT" -m 8 'http://ip-api.com/line/?fields=country,city,isp' 2>$null) -join ' / '
    Log "OK   $($n.label) | $($n.type) $($n.server):$($n.server_port) | $ip"
    $ok = $true
    $script:pid_sb = $p.Id
    break
  } else {
    Log "FAIL $($n.label) ($($n.type) $($n.server):$($n.server_port)) code=$code"
    $p.Kill()
  }
}

if (-not $ok) { Log 'ERR all nodes failed'; exit 2 }

if (-not $NoSysProxy) {
  $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
  Set-ItemProperty $k -Name ProxyEnable -Value 1 -Type DWord
  Set-ItemProperty $k -Name ProxyServer -Value "127.0.0.1:$PORT" -Type String
  Set-ItemProperty $k -Name ProxyOverride -Value '<local>;localhost;127.*;10.*;192.168.*' -Type String
  Log "sysproxy -> 127.0.0.1:$PORT (pid=$($script:pid_sb))"
}
Log "DONE pid=$($script:pid_sb)"
exit 0
