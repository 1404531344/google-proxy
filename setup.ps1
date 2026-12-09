param([switch]$SkipTest)

# 一次性初始化：检查 sing-box、把 links.txt 里的分享链接转成 nodes_all.json
# 用法：powershell -ExecutionPolicy Bypass -File setup.ps1

$ErrorActionPreference = 'Stop'
$DIR = Split-Path -Parent $MyInvocation.MyCommand.Definition
. (Join-Path $DIR 'lib\Common.ps1')
. (Join-Path $DIR 'lib\Links.ps1')

Write-Host "工作目录: $DIR"
Write-Host ''

# 1) sing-box
$SB = Find-SingBox $DIR
if ($SB) {
    Write-Host "[1/3] sing-box: $SB"
    try { $v = (& $SB version 2>$null | Select-Object -First 1); if ($v) { Write-Host "      $v" } } catch { }
} else {
    Write-Host '[1/3] 缺少 sing-box.exe' -ForegroundColor Yellow
    Write-Host '      去 https://github.com/SagerNet/sing-box/releases 下载 windows-amd64 版，'
    Write-Host "      解压后把 sing-box.exe 放到：$DIR"
    Write-Host '      （或设置环境变量 SINGBOX_PATH 指向它）'
    Write-Host ''
}

# 2) 节点
$linksPath = Join-Path $DIR 'links.txt'
Write-Host "[2/3] 读取 $linksPath"
if (-not (Test-Path -LiteralPath $linksPath)) {
    $tpl = Join-Path $DIR 'links.example.txt'
    if (Test-Path -LiteralPath $tpl) { Copy-Item -LiteralPath $tpl -Destination $linksPath -Force }
    Write-Host '      links.txt 不存在，已从 links.example.txt 复制一份模板' -ForegroundColor Yellow
    Write-Host '      把分享链接粘进 links.txt 后，再运行一次本脚本' -ForegroundColor Yellow
    exit 0
}

$lines = Get-Content -LiteralPath $linksPath -Encoding UTF8
$nodes = ConvertFrom-ShareLinks -Lines $lines
if ($nodes.Count -eq 0) {
    Write-Host '      links.txt 里没解析出可用节点（检查是不是粘成了网页链接或订阅地址）' -ForegroundColor Yellow
    exit 1
}
Write-Nodes -Dir $DIR -Nodes $nodes
Write-Host "      生成 $($nodes.Count) 个节点 -> nodes_all.json"
$nodes | Select-Object -First 8 | ForEach-Object { Write-Host "        - $($_.label)  [$($_.type)] $($_.server):$($_.server_port)" }

# 3) 冒烟测试
Write-Host '[3/3] 结束'
Write-Host ''
Write-Host '下一步：双击 Start.vbs 打开界面，点中间大按钮连接。' -ForegroundColor Green
if ($SB) { Write-Host '第一次连接要逐个握手，慢十几秒是正常的。' }
