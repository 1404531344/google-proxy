param([string]$DIR = (Split-Path -Parent $MyInvocation.MyCommand.Definition))
$ErrorActionPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# 公共函数：找 sing-box、读写节点表
. (Join-Path $DIR 'lib\Common.ps1')
. (Join-Path $DIR 'lib\Links.ps1')

$SB    = Find-SingBox $DIR
if (-not $SB) { $SB = 'sing-box.exe' }   # 退回 PATH，启动时会明确报错
$CFG   = Join-Path $DIR 'proxy_run.json'
$PORT  = 10808
$REGP  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'

$script:sbPid    = 0
$script:startAt  = $null
$script:latency  = ''
$script:exitInfo = ''
$script:mode     = 'rule'
$script:busy     = $false
$script:refreshing = $false
$script:userPicked = $false
$script:scanning   = $false

# 启动时清掉上次被强杀留下的残留（sing-box 进程 / 系统代理）
try {
  Get-Process sing-box -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Set-ItemProperty $REGP -Name ProxyEnable -Value 0 -Type DWord -ErrorAction SilentlyContinue
} catch { }

# 节点表：没有就先用 links.txt 自动生成一份
$nodesPath = Join-Path $DIR 'nodes_all.json'
if (-not (Test-Path -LiteralPath $nodesPath)) {
  $linksPath = Join-Path $DIR 'links.txt'
  if (Test-Path -LiteralPath $linksPath) {
    $gen = ConvertFrom-ShareLinks -Lines (Get-Content -LiteralPath $linksPath -Encoding UTF8)
    if ($gen.Count -gt 0) { Write-Nodes -Dir $DIR -Nodes $gen }
  }
}
$allNodes = @(Read-Nodes $DIR)
if ($allNodes.Count -eq 0) {
  [void][System.Windows.Forms.MessageBox]::Show("没找到节点。`r`n`r`n把分享链接一行一条粘到：`r`n$DIR\links.txt`r`n`r`n然后运行一次 setup.ps1，再重新打开本程序。", '谷歌代理')
}
$rank = { param($l)
  if ($l -match '香港') { 0 } elseif ($l -match '台湾') { 1 } elseif ($l -match '日本') { 2 }
  elseif ($l -match '新加坡|韩国') { 3 } else { 4 } }

foreach ($n in $allNodes) {
  $n | Add-Member -NotePropertyName lat  -NotePropertyValue (-1) -Force
  $n | Add-Member -NotePropertyName disp -NotePropertyValue $n.label -Force
}

# ---------- 节点测速（TCP 握手时延，只用来比较谁快，不是网速） ----------
# ---------- 节点测速：起一个临时 sing-box（全节点 + clash API），用服务端真实代理延迟 ----------
$PROBEPORT = 10809
$APIPORT   = 19090
$PROBECFG  = Join-Path $DIR 'proxy_probe.json'

function WriteProbeCfg {
  $obs = @()
  $tags = @()
  for ($i = 0; $i -lt $allNodes.Count; $i++) {
    $n = $allNodes[$i]
    $ob = [ordered]@{ tag = "n$i" }
    foreach ($p in $n.PSObject.Properties) {
      if ($p.Name -notin @('label', 'lat', 'disp', 'tag')) { $ob[$p.Name] = $p.Value }
    }
    if ($ob['tls'] -and $ob['tls'].reality -and -not $ob['tls'].utls) {
      $ob['tls'] | Add-Member -NotePropertyName utls -NotePropertyValue ([pscustomobject]@{ enabled = $true; fingerprint = 'chrome' }) -Force
    }
    $obs += $ob
    $tags += "n$i"
  }
  $obs += @{ type = 'selector'; tag = 'sel'; outbounds = $tags; default = $tags[0] }
  $sbCfg = [ordered]@{
    log          = @{ level = 'error' }
    inbounds     = @(@{ type = 'mixed'; tag = 'in'; listen = '127.0.0.1'; listen_port = $PROBEPORT })
    outbounds    = $obs
    route        = @{ final = 'sel' }
    experimental = @{ clash_api = @{ external_controller = "127.0.0.1:$APIPORT" } }
  }
  $json = $sbCfg | ConvertTo-Json -Depth 12
  [IO.File]::WriteAllText($PROBECFG, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Measure-Latency {
  WriteProbeCfg
  Get-Process sing-box -ErrorAction SilentlyContinue | Where-Object {
    $_.CommandLine -eq $null
  } | Out-Null
  $probe = Start-Process -FilePath $SB -ArgumentList @('run', '-c', $PROBECFG) -PassThru -WindowStyle Hidden
  Start-Sleep -Milliseconds 1300
  if ($probe.HasExited) {
    foreach ($n in $allNodes) { $n.lat = -1 }
    return
  }
  $tags = @()
  for ($i = 0; $i -lt $allNodes.Count; $i++) { $tags += "n$i" }
  if ($PSVersionTable.PSVersion.Major -ge 7) {
    $delays = $tags | ForEach-Object -Parallel {
      try {
        $r = Invoke-RestMethod -Uri "http://127.0.0.1:19090/proxies/$_/delay?timeout=2500&url=http%3A%2F%2Fwww.gstatic.com%2Fgenerate_204" -TimeoutSec 6
        if ($r.delay -ne $null) { [int]$r.delay } else { -1 }
      } catch { -1 }
    } -ThrottleLimit 12
  } else {
    # PowerShell 5.1 没有 -Parallel，退回串行（慢一点但能跑）
    $delays = @()
    foreach ($t in $tags) {
      try {
        $r = Invoke-RestMethod -Uri "http://127.0.0.1:19090/proxies/$t/delay?timeout=2500&url=http%3A%2F%2Fwww.gstatic.com%2Fgenerate_204" -TimeoutSec 6
        if ($r.delay -ne $null) { $delays += [int]$r.delay } else { $delays += -1 }
      } catch { $delays += -1 }
    }
  }
  for ($i = 0; $i -lt $allNodes.Count; $i++) {
    $allNodes[$i].lat = if ($delays[$i] -ne $null) { [int]$delays[$i] } else { -1 }
  }
  try { $probe.Kill() } catch { }
  Start-Sleep -Milliseconds 200
}

function Refresh-NodeList {
  $sel = $null
  if ($script:cbNode -and $script:cbNode.SelectedItem) { $sel = $script:cbNode.SelectedItem.label }
  foreach ($n in $allNodes) {
    $t = if ($n.lat -lt 0) { '×' } else { "$($n.lat) ms" }
    $base = ($n.label -replace '\s*·\s*\d+\s*ms\s*$', '')
    $n.disp = "{0}   ·   {1}" -f $base, $t
  }
  $sorted = $allNodes | Sort-Object `
    @{ Expression = { if ($_.lat -lt 0) { 999999 } else { $_.lat } } }, `
    @{ Expression = { & $rank $_.label } }
  $script:refreshing = $true
  $script:cbNode.BeginUpdate()
  $script:cbNode.Items.Clear()
  foreach ($n in $sorted) { [void]$script:cbNode.Items.Add($n) }
  $script:cbNode.EndUpdate()
  $idx = 0
  if ($script:userPicked -and $sel) {
    for ($i = 0; $i -lt $script:cbNode.Items.Count; $i++) {
      if ($script:cbNode.Items[$i].label -eq $sel) { $idx = $i; break }
    }
  }
  $script:cbNode.SelectedIndex = $idx
  $script:refreshing = $false
}

function Rescan-Nodes {
  if ($script:scanning) { return }
  $script:scanning = $true
  $script:btnScan.Enabled = $false
  $script:btnScan.Text = '测速中'
  $keep = $null
  if ($script:cbNode.SelectedItem) { $keep = $script:cbNode.SelectedItem.label }
  $wasOn = [bool]$script:sbPid
  if ($wasOn) { StopProxy; SyncUI }
  $script:lblLog.Text = '正在重新测速…'
  [System.Windows.Forms.Application]::DoEvents()

  # 从节点池补一批新候选（免费节点会失效，每次刷新捞点新的进来一起测）
  $poolP = Join-Path $DIR 'pool_all.json'
  if (Test-Path $poolP) {
    $pool = Get-Content $poolP -Raw -Encoding UTF8 | ConvertFrom-Json
    $have = @{}
    foreach ($n in $allNodes) { $have["$($n.server):$($n.server_port)"] = 1 }
    $fresh = @($pool | Where-Object { -not $have["$($_.server):$($_.server_port)"] })
    if ($fresh.Count -gt 0) {
      $take = [Math]::Min(140, $fresh.Count)
      $extra = $fresh | Get-Random -Count $take
      foreach ($e in $extra) {
        $e2 = $e | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $e2 | Add-Member -NotePropertyName lat  -NotePropertyValue (-1) -Force
        $e2 | Add-Member -NotePropertyName disp -NotePropertyValue $e2.label -Force
        $script:allNodes += $e2
      }
      $script:lblLog.Text = ('正在测速（{0} 个候选，约 30 秒）…' -f $script:allNodes.Count)
      [System.Windows.Forms.Application]::DoEvents()
    }
  }

  Measure-Latency
  $ok = @($allNodes | Where-Object { $_.lat -gt 0 } | Sort-Object lat)
  if ($ok.Count -eq 0) {
    $script:lblLog.Text = '一个都没测通，过会儿再点一次'
  } else {
    $persist = @()
    foreach ($n in $ok) {
      $o = [ordered]@{}
      foreach ($p in $n.PSObject.Properties) {
        if ($p.Name -notin @('disp', 'label', 'lat')) { $o[$p.Name] = $p.Value }
      }
      $o['label'] = ($n.label -replace '\s*·\s*\d+\s*ms\s*$', '')
      $o['lat']   = [int]$n.lat
      $persist += [pscustomobject]$o
    }
    $path = Join-Path $DIR 'nodes_all.json'
    [IO.File]::WriteAllText($path, ($persist | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
    $script:allNodes = $ok
    $script:lblLog.Text = ('可用 {0} 个，已按延迟排好' -f $ok.Count)
    if ($keep) { $script:userPicked = $true }
  }
  Refresh-NodeList
  $script:btnScan.Text = '刷新'
  $script:btnScan.Enabled = $true
  $script:scanning = $false
}

function SetSysProxy([bool]$on) {
  if ($on) {
    Set-ItemProperty $REGP -Name ProxyEnable -Value 1 -Type DWord
    Set-ItemProperty $REGP -Name ProxyServer -Value "127.0.0.1:$PORT" -Type String
    Set-ItemProperty $REGP -Name ProxyOverride -Value '<local>;localhost;127.*;10.*;192.168.*' -Type String
  } else {
    Set-ItemProperty $REGP -Name ProxyEnable -Value 0 -Type DWord
  }
}

function WriteCfg($node) {
  $ob = [ordered]@{ tag = 'proxy' }
  foreach ($p in $node.PSObject.Properties) {
    if ($p.Name -notin @('label', 'lat', 'disp', 'tag')) { $ob[$p.Name] = $p.Value }
  }
  if ($ob['tls'] -and $ob['tls'].reality -and -not $ob['tls'].utls) {
    $ob['tls'] | Add-Member -NotePropertyName utls -NotePropertyValue ([pscustomobject]@{ enabled = $true; fingerprint = 'chrome' }) -Force
  }
  $route = [ordered]@{ final = 'proxy' }
  if ($script:mode -eq 'rule') {
    $route.rules = @(
      @{ ip_is_private = $true; outbound = 'direct' },
      @{ domain_suffix = @('.cn', '.baidu.com', '.qq.com', '.taobao.com', '.tmall.com',
                          '.jd.com', '.weibo.com', '.bilibili.com', '.zhihu.com', '.163.com',
                          '.126.com', '.sina.com', '.sohu.com', '.youku.com', '.iqiyi.com',
                          '.aliyun.com', '.alipay.com', '.tencent.com', '.weixin.qq.com',
                          '.douyin.com', '.bytedance.com', '.meituan.com', '.dianping.com',
                          '.ctrip.com', '.12306.cn', '.gov.cn', '.mi.com', '.huawei.com',
                          '.xiaomi.com', '.kuaishou.com'); outbound = 'direct' }
    )
  }
  $sbCfg = [ordered]@{
    log       = @{ level = 'warn' }
    inbounds  = @(@{ type = 'mixed'; tag = 'in'; listen = '127.0.0.1'; listen_port = $PORT })
    outbounds = @($ob, @{ type = 'direct'; tag = 'direct' })
    route     = $route
  }
  $json = $sbCfg | ConvertTo-Json -Depth 12
  [IO.File]::WriteAllText($CFG, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Try-OneNode($node) {
  Get-Process sing-box -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Milliseconds 250
  WriteCfg $node
  $p = Start-Process -FilePath $SB -ArgumentList @('run', '-c', $CFG) -PassThru -WindowStyle Hidden
  Start-Sleep -Milliseconds 1500
  if ($p.HasExited) { return $false }
  $code = & curl.exe -s -o NUL -w '%{http_code}' --socks5-hostname "127.0.0.1:$PORT" -m 10 'https://www.google.com/generate_204'
  if ("$code" -ne '204') { try { $p.Kill() } catch {}; return $false }
  $script:sbPid   = $p.Id
  $script:startAt = Get-Date
  $t = & curl.exe -s -o NUL -w '%{time_total}' --socks5-hostname "127.0.0.1:$PORT" -m 10 'https://www.google.com/generate_204'
  $script:latency = [string]([int]([double]$t * 1000)) + ' ms'
  $script:exitInfo = (& curl.exe -s --socks5-hostname "127.0.0.1:$PORT" -m 10 'http://ip-api.com/line/?fields=country,city' 2>$null) -join ' / '
  if ($script:chkSys.Checked) { SetSysProxy $true }
  return $true
}

function StartProxy {
  $items = @($script:cbNode.Items)
  if ($items.Count -eq 0) { return $false }
  $startIdx = 0
  if ($script:cbNode.SelectedIndex -ge 0) { $startIdx = $script:cbNode.SelectedIndex }
  # 从当前选中的开始循环往后试，最多试 6 个，先跳过已知测不通的（lat<0）
  $order = @()
  for ($k = 0; $k -lt $items.Count; $k++) { $order += ,$items[($startIdx + $k) % $items.Count] }
  $order = @($order | Where-Object { $_.lat -ge 0 })
  if ($order.Count -eq 0) { $order = @($items) }
  $tryMax = [Math]::Min(6, $order.Count)
  for ($k = 0; $k -lt $tryMax; $k++) {
    $node = $order[$k]
    if ($k -gt 0) {
      $script:lblLog.Text = ('第 {0} 个节点不通，自动换下一个…' -f $k)
      [System.Windows.Forms.Application]::DoEvents()
    }
    if (Try-OneNode $node) {
      # 选中项跟着走到真正连上的那个（refreshing 包裹避免触发 Reconnect 递归）
      $script:refreshing = $true
      for ($i = 0; $i -lt $items.Count; $i++) {
        if ($items[$i].label -eq $node.label) { $script:cbNode.SelectedIndex = $i; break }
      }
      $script:refreshing = $false
      $script:lblLog.Text = ''
      return $true
    }
  }
  return $false
}

function StopProxy {
  if ($script:sbPid) { try { Stop-Process -Id $script:sbPid -Force } catch {} }
  Get-Process sing-box -ErrorAction SilentlyContinue | Stop-Process -Force
  $script:sbPid = 0; $script:startAt = $null; $script:latency = ''; $script:exitInfo = ''
  SetSysProxy $false
}

function SyncUI {
  if ($script:sbPid -ne 0) {
    $script:btn.BackColor = [System.Drawing.Color]::FromArgb(76, 93, 245)
    $d = (Get-Date) - $script:startAt
    $script:lblState.Text = '已连接  ' + $d.ToString('hh\:mm\:ss')
    $script:lblState.ForeColor = [System.Drawing.Color]::FromArgb(76, 93, 245)
    $script:lblSub.Text = "$($script:exitInfo)    $($script:latency)"
  } else {
    $script:btn.BackColor = [System.Drawing.Color]::FromArgb(158, 158, 166)
    $script:lblState.Text = '未连接'
    $script:lblState.ForeColor = [System.Drawing.Color]::FromArgb(90, 90, 98)
    $script:lblSub.Text = '点上方按钮开始连接'
  }
  $script:btn.Invalidate()
}

function Reconnect {
  if ($script:refreshing) { return }
  if ($script:sbPid -eq 0) { return }
  $script:lblState.Text = '切换中…'
  $script:lblState.ForeColor = [System.Drawing.Color]::FromArgb(160, 120, 40)
  [System.Windows.Forms.Application]::DoEvents()
  StopProxy
  if (-not (StartProxy)) { $script:lblLog.Text = '新节点连不上，请再选一个' } else { $script:lblLog.Text = '' }
  SyncUI
}

# ---------- 说明窗口 ----------
$HELP_TEXT = @'
【规则 / 全局】决定哪些网站走代理

规则：只把被墙的网站送出去。
      国内网站（.cn、百度、淘宝、B站、微信等）
      和局域网直连，不绕路。
      → 日常用这个，看视频、下载都不拖慢。

全局：所有流量都走代理。
      → 国外站最稳，但国内站会绕一圈、变慢。
      → 规则模式下某个站打不开，切这个再试。

【系统代理】决定别的软件用不用这条线路

勾上：把 Windows 系统代理指向本程序
      （127.0.0.1:10808）。Edge、Chrome、
      微信等遵守系统代理的软件都会走这条线。
取消：只有自己手动设了代理的软件才走。
      → 平时保持勾上就行。

【节点后面的 ms】

是 sing-box 实际发请求测出来的代理延迟，
不是 ping、也不是网速。数字越小越快；
显示 × 表示这个节点现在连不通，换一个。
列表已按延迟从低到高排好，最上面最快。

点右边的「刷新」会重新测一遍：连不上的
直接剔除，能用的按延迟重排，并写回节点表，
下次打开看到的就是这份干净的列表。
测一次要十几秒，期间别关窗口。

【中间那个大圆按钮】

点一下连接，再点一下断开。连上后圆变蓝、
开始计时，下面会显示出口城市和当前延迟。

【关窗口不是退出】

点右上角 X 只是缩到托盘（任务栏右下角
^ 里），代理继续跑。真要退出：右键托盘
小图标 →「退出（并断开代理）」。
'@

function Show-Help {
  $wasTop = $form.TopMost
  $form.TopMost = $false
  $hf = New-Object System.Windows.Forms.Form
  $hf.Text = '谷歌代理 · 使用说明'
  $hf.ClientSize = New-Object System.Drawing.Size(520, 470)
  $hf.StartPosition = 'CenterParent'
  $hf.FormBorderStyle = 'FixedSingle'
  $hf.MaximizeBox = $false
  $hf.MinimizeBox = $false
  $hf.TopMost = $true
  $hf.ShowInTaskbar = $false
  $hf.BackColor = [System.Drawing.Color]::White
  $hf.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $tb = New-Object System.Windows.Forms.TextBox
  $tb.Multiline = $true
  $tb.ReadOnly = $true
  $tb.ScrollBars = 'Vertical'
  $tb.BorderStyle = 'None'
  $tb.BackColor = [System.Drawing.Color]::White
  $tb.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9.5)
  $tb.Location = New-Object System.Drawing.Point(16, 14)
  $tb.Size = New-Object System.Drawing.Size(488, 400)
  $tb.WordWrap = $true
  $tb.Text = ($HELP_TEXT -replace "`r`n", "`n") -replace "`n", "`r`n"
  $hf.Controls.Add($tb)
  $ok = New-Object System.Windows.Forms.Button
  $ok.Text = '知道了'
  $ok.Size = New-Object System.Drawing.Size(110, 32)
  $ok.Location = New-Object System.Drawing.Point(390, 424)
  $ok.FlatStyle = 'Flat'
  $ok.BackColor = [System.Drawing.Color]::FromArgb(76, 93, 245)
  $ok.ForeColor = [System.Drawing.Color]::White
  $ok.Add_Click({ $hf.Close() })
  $hf.Controls.Add($ok)
  $hf.Add_Shown({ $tb.Select(0, 0); $ok.Focus() })
  [void]$hf.ShowDialog($form)
  $form.TopMost = $wasTop
}

# ---------- 界面 ----------
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Google 代理'
$form.ClientSize = New-Object System.Drawing.Size(400, 520)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.TopMost = $true
$form.BackColor = [System.Drawing.Color]::White
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)

$chkSys = New-Object System.Windows.Forms.CheckBox
$chkSys.Text = '系统代理'
$chkSys.AutoSize = $true
$chkSys.Checked = $true
$chkSys.Location = New-Object System.Drawing.Point(292, 16)
$chkSys.Add_CheckedChanged({ if ($script:sbPid) { SetSysProxy $script:chkSys.Checked } })
$form.Controls.Add($chkSys)
$script:chkSys = $chkSys

$btn = New-Object System.Windows.Forms.Panel
$btn.Size = New-Object System.Drawing.Size(120, 120)
$btn.Location = New-Object System.Drawing.Point(140, 54)
$btn.BackColor = [System.Drawing.Color]::FromArgb(158, 158, 166)
$btn.Cursor = 'Hand'
$gp = New-Object System.Drawing.Drawing2D.GraphicsPath
$gp.AddEllipse(0, 0, 120, 120)
$btn.Region = New-Object System.Drawing.Region($gp)
$form.Controls.Add($btn)
$script:btn = $btn

$btn.Add_Paint({
  param($s, $e)
  $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $br = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
  if ($script:sbPid -ne 0) {
    $e.Graphics.FillRectangle($br, 44, 36, 11, 48)
    $e.Graphics.FillRectangle($br, 65, 36, 11, 48)
  } else {
    $pts = @(
      (New-Object System.Drawing.Point (48, 36)),
      (New-Object System.Drawing.Point (48, 84)),
      (New-Object System.Drawing.Point (86, 60))
    )
    $e.Graphics.FillPolygon($br, $pts)
  }
  $br.Dispose()
})

$lblState = New-Object System.Windows.Forms.Label
$lblState.Text = '未连接'
$lblState.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 12, [System.Drawing.FontStyle]::Bold)
$lblState.TextAlign = 'MiddleCenter'
$lblState.Location = New-Object System.Drawing.Point(0, 186)
$lblState.Size = New-Object System.Drawing.Size(400, 30)
$lblState.ForeColor = [System.Drawing.Color]::FromArgb(90, 90, 98)
$form.Controls.Add($lblState)
$script:lblState = $lblState

$lblSub = New-Object System.Windows.Forms.Label
$lblSub.Text = '点上方按钮开始连接'
$lblSub.TextAlign = 'MiddleCenter'
$lblSub.Location = New-Object System.Drawing.Point(0, 216)
$lblSub.Size = New-Object System.Drawing.Size(400, 22)
$lblSub.ForeColor = [System.Drawing.Color]::FromArgb(125, 125, 135)
$form.Controls.Add($lblSub)
$script:lblSub = $lblSub

$lblNode = New-Object System.Windows.Forms.Label
$lblNode.Text = '节点（按延迟排序，越小越快）'
$lblNode.Location = New-Object System.Drawing.Point(34, 254)
$lblNode.Size = New-Object System.Drawing.Size(300, 20)
$lblNode.ForeColor = [System.Drawing.Color]::FromArgb(120, 120, 130)
$form.Controls.Add($lblNode)

$cbNode = New-Object System.Windows.Forms.ComboBox
$cbNode.DropDownStyle = 'DropDownList'
$cbNode.Location = New-Object System.Drawing.Point(34, 276)
$cbNode.Size = New-Object System.Drawing.Size(262, 26)
$cbNode.DropDownWidth = 380
$cbNode.DisplayMember = 'disp'
$form.Controls.Add($cbNode)
$script:cbNode = $cbNode

$btnScan = New-Object System.Windows.Forms.Button
$btnScan.Text = '刷新'
$btnScan.Location = New-Object System.Drawing.Point(304, 275)
$btnScan.Size = New-Object System.Drawing.Size(62, 28)
$btnScan.FlatStyle = 'Flat'
$btnScan.BackColor = [System.Drawing.Color]::FromArgb(240, 240, 244)
$btnScan.ForeColor = [System.Drawing.Color]::FromArgb(60, 60, 70)
$btnScan.Add_Click({ Rescan-Nodes })
$form.Controls.Add($btnScan)
$script:btnScan = $btnScan

$lblMode = New-Object System.Windows.Forms.Label
$lblMode.Text = '模式'
$lblMode.Location = New-Object System.Drawing.Point(34, 314)
$lblMode.Size = New-Object System.Drawing.Size(60, 20)
$lblMode.ForeColor = [System.Drawing.Color]::FromArgb(120, 120, 130)
$form.Controls.Add($lblMode)

$pnlSeg = New-Object System.Windows.Forms.Panel
$pnlSeg.Location = New-Object System.Drawing.Point(34, 336)
$pnlSeg.Size = New-Object System.Drawing.Size(330, 38)
$pnlSeg.BackColor = [System.Drawing.Color]::FromArgb(240, 240, 244)
$form.Controls.Add($pnlSeg)

$btnRule = New-Object System.Windows.Forms.Button
$btnRule.Text = '规则'
$btnRule.FlatStyle = 'Flat'
$btnRule.FlatAppearance.BorderSize = 0
$btnRule.Location = New-Object System.Drawing.Point(3, 3)
$btnRule.Size = New-Object System.Drawing.Size(160, 32)
$btnRule.BackColor = [System.Drawing.Color]::FromArgb(76, 93, 245)
$btnRule.ForeColor = [System.Drawing.Color]::White
$btnRule.Parent = $pnlSeg
$script:btnRule = $btnRule

$btnGlobal = New-Object System.Windows.Forms.Button
$btnGlobal.Text = '全局'
$btnGlobal.FlatStyle = 'Flat'
$btnGlobal.FlatAppearance.BorderSize = 0
$btnGlobal.Location = New-Object System.Drawing.Point(167, 3)
$btnGlobal.Size = New-Object System.Drawing.Size(160, 32)
$btnGlobal.BackColor = [System.Drawing.Color]::FromArgb(240, 240, 244)
$btnGlobal.ForeColor = [System.Drawing.Color]::FromArgb(60, 60, 70)
$btnGlobal.Parent = $pnlSeg
$script:btnGlobal = $btnGlobal

$btnRule.Add_Click({
  if ($script:mode -eq 'rule') { return }
  $script:mode = 'rule'
  $script:btnRule.BackColor = [System.Drawing.Color]::FromArgb(76, 93, 245)
  $script:btnRule.ForeColor = [System.Drawing.Color]::White
  $script:btnGlobal.BackColor = [System.Drawing.Color]::FromArgb(240, 240, 244)
  $script:btnGlobal.ForeColor = [System.Drawing.Color]::FromArgb(60, 60, 70)
  Reconnect
})
$btnGlobal.Add_Click({
  if ($script:mode -eq 'global') { return }
  $script:mode = 'global'
  $script:btnGlobal.BackColor = [System.Drawing.Color]::FromArgb(76, 93, 245)
  $script:btnGlobal.ForeColor = [System.Drawing.Color]::White
  $script:btnRule.BackColor = [System.Drawing.Color]::FromArgb(240, 240, 244)
  $script:btnRule.ForeColor = [System.Drawing.Color]::FromArgb(60, 60, 70)
  Reconnect
})
$cbNode.Add_SelectedIndexChanged({ if (-not $script:refreshing) { $script:userPicked = $true }; Reconnect })

$lblTip = New-Object System.Windows.Forms.Label
$lblTip.Text = '关窗口会缩到托盘（右下角 ^ 里），右键图标可退出'
$lblTip.TextAlign = 'MiddleCenter'
$lblTip.Location = New-Object System.Drawing.Point(0, 388)
$lblTip.Size = New-Object System.Drawing.Size(400, 22)
$lblTip.ForeColor = [System.Drawing.Color]::FromArgb(150, 150, 160)
$form.Controls.Add($lblTip)

$lblLog = New-Object System.Windows.Forms.Label
$lblLog.Text = ''
$lblLog.TextAlign = 'MiddleCenter'
$lblLog.Location = New-Object System.Drawing.Point(0, 412)
$lblLog.Size = New-Object System.Drawing.Size(400, 22)
$lblLog.ForeColor = [System.Drawing.Color]::FromArgb(200, 80, 80)
$form.Controls.Add($lblLog)
$script:lblLog = $lblLog

$lnkHelp = New-Object System.Windows.Forms.Button
$lnkHelp.Text = '?  说明：规则 / 全局 / 系统代理'
$lnkHelp.FlatStyle = 'Flat'
$lnkHelp.BackColor = [System.Drawing.Color]::FromArgb(240, 240, 244)
$lnkHelp.ForeColor = [System.Drawing.Color]::FromArgb(60, 60, 70)
$lnkHelp.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 205, 212)
$lnkHelp.FlatAppearance.BorderSize = 1
$lnkHelp.Size = New-Object System.Drawing.Size(220, 32)
$lnkHelp.Location = New-Object System.Drawing.Point(90, 442)
$lnkHelp.Cursor = 'Hand'
$lnkHelp.Add_Click({ Show-Help })
$form.Controls.Add($lnkHelp)

$btn.Add_Click({
  if ($script:busy) { return }
  $script:busy = $true
  if ($script:sbPid) {
    StopProxy
    $script:lblLog.Text = ''
    SyncUI
  } else {
    $script:lblState.Text = '连接中…'
    $script:lblState.ForeColor = [System.Drawing.Color]::FromArgb(160, 120, 40)
    $script:lblSub.Text = '正在握手，请稍候'
    $script:lblLog.Text = ''
    [System.Windows.Forms.Application]::DoEvents()
    if (-not (StartProxy)) { $script:lblLog.Text = '这个节点连不上，换一个再试' }
    SyncUI
  }
  $script:busy = $false
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({ if ($script:sbPid) { SyncUI } })
$timer.Start()

Add-Type @"
using System; using System.Runtime.InteropServices;
public class WSh {
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int t, uint f);
}
"@

$tmrProbe = New-Object System.Windows.Forms.Timer
$tmrProbe.Interval = 500
$tmrProbe.Add_Tick({
  $tmrProbe.Stop()
  $script:lblLog.ForeColor = [System.Drawing.Color]::FromArgb(150, 150, 160)
  $script:lblLog.Text = '正在测速…'
  [System.Windows.Forms.Application]::DoEvents()
  Measure-Latency
  Refresh-NodeList
  $script:lblLog.Text = ''
  $script:lblLog.ForeColor = [System.Drawing.Color]::FromArgb(200, 80, 80)
})

$form.Add_Shown({
  Refresh-NodeList
  SyncUI
  [WSh]::ShowWindow($form.Handle, 5) | Out-Null
  [WSh]::SetWindowPos($form.Handle, [IntPtr](-1), 0, 0, 0, 0, 0x0003) | Out-Null
  [WSh]::SetForegroundWindow($form.Handle) | Out-Null
  $form.Activate()
  $tmrProbe.Start()
})

# ---------- 托盘图标 ----------
$script:reallyExit = $false
$ni = New-Object System.Windows.Forms.NotifyIcon
$icoPath = "C:\Users\fz\AppData\Local\Programs\Antigravity\Antigravity.exe"
if (Test-Path $icoPath) { $ni.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($icoPath) }
else { $ni.Icon = [System.Drawing.SystemIcons]::Shield }
$ni.Text = '谷歌代理'
$ni.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miShow = $menu.Items.Add('显示主界面')
$miToggle = $menu.Items.Add('连接 / 断开')
$miExit = $menu.Items.Add('退出（并断开代理）')
$ni.ContextMenuStrip = $menu

$miShow.Add_Click({
  $script:form.Show()
  $script:form.WindowState = 'Normal'
  [WSh]::ShowWindow($script:form.Handle, 5) | Out-Null
  [WSh]::SetWindowPos($script:form.Handle, [IntPtr](-1), 0, 0, 0, 0, 0x0003) | Out-Null
  $script:form.Activate()
})

$miToggle.Add_Click({
  if ($script:busy) { return }
  $script:busy = $true
  if ($script:sbPid) { StopProxy; SyncUI }
  else {
    if (-not (StartProxy)) { $script:lblLog.Text = '这个节点连不上，换一个再试' } else { $script:lblLog.Text = '' }
    SyncUI
  }
  $script:busy = $false
})

$miExit.Add_Click({
  $script:reallyExit = $true
  $ni.Visible = $false
  StopProxy
  $script:form.Close()
})

$ni.Add_DoubleClick({
  $script:form.Show()
  $script:form.WindowState = 'Normal'
  [WSh]::ShowWindow($script:form.Handle, 5) | Out-Null
  [WSh]::SetWindowPos($script:form.Handle, [IntPtr](-1), 0, 0, 0, 0, 0x0003) | Out-Null
  $script:form.Activate()
})

$script:form = $form

$form.Add_FormClosing({
  param($s, $e)
  if (-not $script:reallyExit) {
    $e.Cancel = $true
    $form.Hide()
    $ni.ShowBalloonTip(1500, '谷歌代理', '已最小化到托盘，代理继续运行；右键托盘图标可退出', [System.Windows.Forms.ToolTipIcon]::Info)
  } else {
    StopProxy
    $ni.Visible = $false
    $ni.Dispose()
  }
})

[System.Windows.Forms.Application]::Run($form)
