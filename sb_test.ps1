param(
  [string]$Type,
  [string]$Server,
  [int]$Port,
  [string]$Password,
  [string]$Uuid,
  [string]$Sni,
  [string]$Pbk,
  [string]$Sid,
  [string]$WsPath,
  [string]$WsHost,
  [string]$Method,
  [string]$Fp = "chrome",
  [int]$LocalPort = 20808
)
$ErrorActionPreference = "Continue"
$dir = "D:\Tools\anti"
$sbPath = "D:\WorkBuddy\2026-11-27-00-26-25\v2rayN-windows-64\v2rayN-windows-64\bin\sing_box\sing-box.exe"

$tls = @{ enabled = $true }
if ($Sni) { $tls.server_name = $Sni }
$tls.insecure = $true
if ($Fp) { $tls.utls = @{ enabled = $true; fingerprint = $Fp } }

$ob = @{ tag = "proxy"; server = $Server; server_port = $Port }
switch ($Type) {
  "anytls" { $ob.type = "anytls"; $ob.password = $Password; $ob.tls = $tls }
  "ss"     { $ob.type = "shadowsocks"; $ob.method = $Method; $ob.password = $Password }
  "vless"  {
    $ob.type = "vless"; $ob.uuid = $Uuid
    if ($Pbk) {
      $ob.tls = @{ enabled = $true; server_name = $Sni; utls = @{ enabled = $true; fingerprint = $Fp }
                   reality = @{ enabled = $true; public_key = $Pbk; short_id = $Sid } }
    } else { $ob.tls = $tls }
    if ($WsPath) { $ob.transport = @{ type = "ws"; path = $WsPath; headers = @{ Host = $WsHost } } }
  }
}

$cfg = @{
  log = @{ level = "warn" }
  inbounds = @(@{ type = "socks"; tag = "in"; listen = "127.0.0.1"; listen_port = $LocalPort })
  outbounds = @($ob, @{ type = "direct"; tag = "direct" })
  route = @{ final = "proxy" }
}
$cfgFile = "$dir\sb_run.json"
$cfg | ConvertTo-Json -Depth 8 | Set-Content -Path $cfgFile -Encoding UTF8

$p = Start-Process -FilePath $sbPath -ArgumentList @("run","-c",$cfgFile) -PassThru -WindowStyle Hidden -RedirectStandardError "$dir\sb_err.txt"
Start-Sleep -Milliseconds 1800
$res = [ordered]@{ node = "$Type $Server`:$Port"; alive = $false; google = ""; ip = ""; ms = -1 }
$sw = [Diagnostics.Stopwatch]::StartNew()
try {
  $g = & curl.exe -s -o NUL -w "%{http_code}" --socks5-hostname "127.0.0.1:$LocalPort" -m 10 "https://www.google.com/generate_204" 2>$null
  $res.google = "$g"
  if ("$g" -eq "204") { $res.alive = $true }
} catch { $res.google = "curl-fail" }
if ($res.alive) {
  try {
    $ip = & curl.exe -s --socks5-hostname "127.0.0.1:$LocalPort" -m 10 "http://ip-api.com/line/?fields=country,city,isp" 2>$null
    $res.ip = ($ip -join " / ")
  } catch {}
}
$sw.Stop(); $res.ms = $sw.ElapsedMilliseconds
try { $p.Kill() } catch {}
$res | ConvertTo-Json -Compress
