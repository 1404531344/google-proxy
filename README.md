# google-proxy

Windows 下的便携代理面板：PowerShell + WinForms 写的界面，转发交给开源内核 [sing-box](https://github.com/SagerNet/sing-box)，节点用你自己粘进去的分享链接。

解压 → 丢一个 `sing-box.exe` → 粘几条节点 → 双击启动。不需要安装，不写系统目录，删文件夹就干净。

## 一键安装（推荐）

到 [Releases](../../releases/latest) 下载 `GoogleProxy-Setup.exe`，双击，等十几秒，装完自动在桌面留一个「谷歌代理」快捷方式，也自动打开了界面。

装到哪：`%LOCALAPPDATA%\GoogleProxy`，不需要管理员权限。卸载在「设置 → 应用 → 已安装应用」里找「谷歌代理」，或者开始菜单里点卸载。

安装包自带 sing-box 内核 + 12 条可用节点 + 323 条候选池，装完就能连。节点掉速或失效时点界面上的「刷新」：它会从候选池里随机再抓 140 条跟现有的节点一起重测，留下能通的，按延迟排好写回 `nodes_all.json`，所以点几次就有新节点可用，不用手工找链接。

想用自己的订阅：把分享链接一行一条写进安装目录的 `links.txt`，跑一次 `setup.ps1`，重开面板即可。


> 安装包未签名，Windows SmartScreen 可能提示“未知发布者”，点“更多信息 → 仍要运行”。

## 免安装用法（三步）


**1. 放内核**

去 [sing-box releases](https://github.com/SagerNet/sing-box/releases) 下 Windows amd64 的 zip，解压出 `sing-box.exe`，放到本目录（和 `Start.vbs` 平级）。

也可以设环境变量 `SINGBOX_PATH` 指向任意位置，或者把它放进 PATH。

**2. 粘节点**

打开 `links.txt`，一行一条分享链接（`vless://` / `ss://` / `anytls://` / `trojan://` / `hysteria2://`），保存。

然后跑一次初始化（右键 `setup.ps1` → 用 PowerShell 运行，或命令行）：

```powershell
powershell -ExecutionPolicy Bypass -File setup.ps1
```

它会检查 sing-box、把链接转成 `nodes_all.json`，并打印前几个节点。没有 Python 也能用——解析是 PowerShell 自己做的。

**3. 启动**

双击 `Start.vbs`。窗口里点中间的大圆按钮连接，连上后圆变蓝、开始计时，下面显示出口城市和延迟。

关窗口只是缩到托盘；真要退出：右键托盘小图标 →「退出（并断开代理）」。

## 目录

```
Start.vbs            便携启动器（自动找 pwsh，找不到退回系统 PowerShell）
ProxyUI.ps1          主界面：窗口 / 托盘 / 节点列表 / 规则-全局 / 系统代理
setup.ps1            一次性初始化：检查内核 + 生成 nodes_all.json
links.txt            你的分享链接（一行一条，以 # 开头的行是注释）
lib\Common.ps1       找 sing-box、读写节点表
lib\Links.ps1        分享链接解析器（vless / ss / anytls / trojan / hysteria2）

proxy-start.ps1      命令行启动：挑可用节点起 sing-box，可选改系统代理
proxy-stop.ps1       停止 sing-box 并把系统代理置 0
scan_pool.ps1        批量测延迟（需要 PowerShell 7），把通了的写回节点表
sb_test.ps1          按参数拼单个节点配置，用来单独调试
gen_nodes.py         同上解析器的 Python 版（可选，不再需要）
launch-antigravity.ps1 / go-tw.ps1   给目标程序注入 HTTP(S)_PROXY 后再启动它
```

## 运行链路

1. `Start.vbs` → 找到 `pwsh.exe`（或退回 `powershell.exe`）→ 无窗口执行 `ProxyUI.ps1`
2. 界面读 `nodes_all.json`；文件不存在但有 `links.txt` 时，会自动先生成一份
3. 点连接 → 把选中节点拼成 `proxy_run.json` → 起 `sing-box run -c proxy_run.json`
4. sing-box 在 `127.0.0.1:10808` 开 `mixed` 入站（HTTP 与 SOCKS5 同端口）
5. 用 `curl` 打 `https://www.google.com/generate_204`，拿到 204 才算连上；不通就自动换下一个，最多试 6 个
6. 需要时写 `HKCU\...\Internet Settings`，把系统代理指向 `127.0.0.1:10808`

测速用的是 sing-box 自带的 clash API（`/proxies/nX/delay`），测的是真实代理延迟，不是 ping 也不是带宽。PowerShell 7 走并行；5.1 自动退回串行，会慢一些。

## 分流

- **规则模式**：内置域名后缀白名单（`.cn`、`.baidu.com`、`.taobao.com`、`.bilibili.com`、`.douyin.com`、`.gov.cn` 等）直连，`ip_is_private` 直连，其余走代理
- **全局模式**：全部走代理

改白名单就在 `ProxyUI.ps1` 的 `WriteCfg` 里加减 `domain_suffix`。

## REALITY 节点

`security=reality` 的 vless 转出来时不带 `utls`，脚本里对此做了兜底：检测到 `tls.reality` 且没有 `utls` 就补一份 `fingerprint: chrome`。不加这层，部分节点会因为 TLS 指纹不像浏览器而被拒。

## 常见问题

**双击没反应 / 报“未签名的脚本”**
ZIP 从网页下载会被打上“来自网络”标记。在解压目录跑一次：

```powershell
Get-ChildItem -Recurse | Unblock-File
```

**提示找不到 sing-box.exe**
确认它就在 `Start.vbs` 旁边，名字是 `sing-box.exe`；或者设 `SINGBOX_PATH`。

**窗口打开但节点是空的**
`links.txt` 里没粘东西，或者粘成了订阅地址（要的是 `vless://...` 这种单条链接）。粘好后跑 `setup.ps1`。

**连不上**
免费节点寿命很短，列表里显示 `×` 的直接跳过。点「刷新」会重新测一遍，能把死的剔掉。

## 注意

- 免费公共节点的服务器是陌生人的，链路上能看到你访问了哪些域名（SNI）、什么时候、多少流量。**只拿来查资料，别在上面登账号、付款。**
- 系统代理是全机生效的；进程被强杀却没清注册表时，表现就是“突然全网断网”。`ProxyUI.ps1` 启动时会先清残留的 `sing-box` 和 `ProxyEnable`，这段自愈逻辑别删。
- `tls.insecure`、明文 ws 的节点能用但不安全，优先选带 TLS / REALITY 的。
- 节点数据、日志、截图都不进仓库（见 `.gitignore`）。

## 许可

自用为主，随取随改，不提供可用性保证。
