$ErrorActionPreference = 'Continue'
$DIR = Split-Path -Parent $MyInvocation.MyCommand.Definition
if ($PSVersionTable.PSVersion.Major -lt 7) { Write-Host '批量测速需要 PowerShell 7；请改用界面里的「刷新」按钮'; exit 1 }
. (Join-Path $DIR 'lib\Common.ps1')
$SB  = Find-SingBox $DIR
if (-not $SB) { Write-Host "找不到 sing-box.exe，放到 $DIR 或设置 SINGBOX_PATH"; exit 1 }
$pool = Get-Content "$DIR\pool_all.json" -Raw -Encoding UTF8 | ConvertFrom-Json

# 去重 + 打 utls 补丁
$seen = @{}
$nodes = @()
foreach($ob in $pool){
  $key = "$($ob.type)|$($ob.server)|$($ob.server_port)|$($ob.uuid)$($ob.password)"
  if($seen.ContainsKey($key)){ continue }
  $seen[$key] = 1
  if($ob.tls -and $ob.tls.reality -and -not $ob.tls.utls){
    $ob.tls | Add-Member -NotePropertyName utls -NotePropertyValue ([pscustomobject]@{enabled=$true;fingerprint='chrome'}) -Force
  }
  $nodes += $ob
}
Write-Host "去重后节点: $($nodes.Count)"

$outb = @([pscustomobject]@{type='direct';tag='direct'})
$tags = @()
for($i=0;$i -lt $nodes.Count;$i++){
  $o = $nodes[$i] | Select-Object *
  if ($o.PSObject.Properties['label']) { $o.PSObject.Properties.Remove('label') }
  $o | Add-Member -NotePropertyName tag -NotePropertyValue "n$i" -Force
  $outb += $o
  $tags += "n$i"
}
$g = [pscustomobject]@{type='selector';tag='g';outbounds=$tags;default=$tags[0]}
$outb += $g

$cfg = [pscustomobject]@{
  log = [pscustomobject]@{level='error'}
  inbounds = @([pscustomobject]@{type='mixed';tag='in';listen='127.0.0.1';listen_port=10809})
  outbounds = $outb
  route = [pscustomobject]@{rules=@();final='g'}
  experimental = [pscustomobject]@{clash_api=[pscustomobject]@{external_controller='127.0.0.1:19090'}}
}
$json = $cfg | ConvertTo-Json -Depth 20
[IO.File]::WriteAllText("$DIR\pool_probe.json", $json, [Text.UTF8Encoding]::new($false))

Get-Process sing-box -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500
$p = Start-Process -FilePath $SB -ArgumentList 'run','-c',"$DIR\pool_probe.json" -WindowStyle Hidden -PassThru
Start-Sleep -Seconds 2
if($p.HasExited){ Write-Host "sing-box 启动失败 exit=$($p.ExitCode)"; return }

$url = 'https://www.gstatic.com/generate_204'
$res = @()
$nodes | ForEach-Object -Begin { $i = 0 } -Process {
  $idx = $i
  $res += [pscustomobject]@{ i = $idx; label = $_.label; type = $_.type; server = $_.server; port = $_.server_port; outbound = $_; delay = -1 }
  $i++
}

$res | ForEach-Object -Parallel {
  $u = 'https://www.gstatic.com/generate_204'
  try {
    $r = Invoke-RestMethod -Uri "http://127.0.0.1:19090/proxies/n$($_.i)/delay?timeout=3000&url=$([uri]::EscapeDataString($u))" -TimeoutSec 6 -ErrorAction Stop
    $_ | Add-Member -NotePropertyName delay -NotePropertyValue ([int]$r.delay) -Force
  } catch {
    $_ | Add-Member -NotePropertyName delay -NotePropertyValue -1 -Force
  }
  $_
} -ThrottleLimit 16 | ForEach-Object { $_ }

$ok = $res | Where-Object { $_.delay -gt 0 } | Sort-Object delay
Write-Host "可用: $($ok.Count) / $($res.Count)"
$ok | Select-Object label,type,server,port,delay | Format-Table -Auto | Out-String | Write-Host

if($ok.Count -gt 0){
  $arr = @()
  foreach($x in $ok){
    $o = $x.outbound | Select-Object *
    $o.PSObject.Properties.Remove('tag')
    if ($o.PSObject.Properties['label']) { $o.PSObject.Properties.Remove('label') }
    $o | Add-Member -NotePropertyName label -NotePropertyValue "$($x.label) · $($x.delay)ms" -Force
    $o | Add-Member -NotePropertyName lat -NotePropertyValue $x.delay -Force
    $arr += $o
  }
  [IO.File]::WriteAllText("$DIR\nodes_all.json", ($arr | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
  Write-Host "已写入 nodes_all.json（$($arr.Count) 条，按延迟排序）"
}
Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
Write-Host "done"
