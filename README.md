# google-proxy

一个 Windows 下的小型代理面板：PowerShell + WinForms 写的图形界面，底层转发交给开源的 [sing-box](https://github.com/SagerNet/sing-box)，节点来自公开分享的免费链接。

不是任何官方客户端，只做三件事：管节点、测延迟、开/关本地代理。

## 结构

```
ProxyUI.vbs          无窗口启动器（wscript 拉起 pwsh 跑 ProxyUI.ps1）
ProxyUI.ps1          主界面：窗口、托盘、节点列表、规则/全局切换、系统代理开关
proxy-start.ps1      命令行启动：挑一个可用节点起 sing-box，可选改系统代理
proxy-stop.ps1       停止 sing-box 并把系统代理置 0
gen_nodes.py         把分享链接（vless / ss / anytls）解析成 sing-box outbound，输出 nodes_all.json
scan_pool.ps1        批量测延迟：起一个带 clash_api 的 sing-box，并发打 /proxies/nX/delay
sb_test.ps1          按参数手搓单个节点的配置，用来单独调试
launch-antigravity.ps1  给 Electron/Go 程序注入 HTTP(S)_PROXY 后再启动目标程序
go-tw.ps1            同上，但先起一个指定地区（默认台湾）的节点
```

## 运行链路

1. 双击 `ProxyUI.vbs` → `wscript.exe` 静默执行 → `pwsh.exe -NoProfile -STA -File ProxyUI.ps1`
2. 界面读 `nodes_all.json`，列出节点并按延迟排序
3. 点连接 → 把选中节点拼成 `proxy_run.json` → 起 `sing-box run -c proxy_run.json`
4. sing-box 在 `127.0.0.1:10808` 开 `mixed` 入站（HTTP + SOCKS5 同端口）
5. 用 `curl` 打 `https://www.google.com/generate_204`，拿到 204 才算连上；失败自动顺延下一个，最多试 6 个
6. 需要时写注册表 `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`，把系统代理指向 `127.0.0.1:10808`

## 前置条件

- Windows + PowerShell 7（`pwsh.exe`）
- 一个 `sing-box.exe`（本项目只调用它，不打包它；自己去官方发布页下）
- Python 3（只有 `gen_nodes.py` 需要）
- `curl.exe`（Win10 1803 以后自带）

## 要改的地方

代码里的路径是作者本机的绝对路径，用之前改两处：

| 文件 | 变量 / 位置 | 说明 |
| --- | --- | --- |
| `ProxyUI.ps1` | `$SB` | 指向你的 `sing-box.exe` |
| `ProxyUI.ps1` | `param($DIR = ...)` | 本目录 |
| `proxy-start.ps1` | `$SB` | 同上 |
| `scan_pool.ps1` | `$SB` | 同上 |
| `ProxyUI.vbs` | `pwsh` 与 `script` 两行 | pwsh 和 ProxyUI.ps1 的实际路径 |

## 节点从哪来

节点不是内置的，需要你自己提供。把分享链接一行一条放进 `paw.txt` / `rip.txt`（支持 `vless://`、`ss://`、`anytls://`），然后：

```bash
python gen_nodes.py          # 生成 nodes_all.json
```

要批量筛可用节点，把一批 outbound 存成 `pool_all.json` 再：

```powershell
.\scan_pool.ps1              # 测延迟，把通的写回 nodes_all.json
```

界面上的「刷新」按钮做的是同一件事：从 `pool_all.json` 随机再捞一批候选，一起测速、剔除失效、按延迟重排。

## 分流

- **规则模式**：内置一张域名后缀白名单（`.cn`、`.baidu.com`、`.taobao.com`、`.bilibili.com`、`.douyin.com`、`.gov.cn` 等）走直连，`ip_is_private` 也直连，其余走代理
- **全局模式**：全部走代理

白名单在 `ProxyUI.ps1` 的 `WriteCfg` 里，直接加减 `domain_suffix` 即可。

## REALITY 节点的 utls 补丁

`gen_nodes.py` 把 `security=reality` 的 vless 转出来时不带 `utls`，脚本里对此做了兜底：检测到 `tls.reality` 且没有 `utls` 时补一份 `fingerprint: chrome`。不加这层，部分 REALITY 节点会因为 TLS 指纹不像浏览器而被拒。

## 注意

- 免费公共节点的服务器是陌生人的，链路上能看到你访问了哪些域名（SNI）、什么时间、多少流量。**只拿来查资料，不要在上面登账号、付款。**
- 节点寿命很短，失效是常态，`proxy.log` 里一堆 `exited` 属正常现象。
- 系统代理是全机生效的；进程被强杀却没清注册表时，表现为「突然全网断网」。`ProxyUI.ps1` 启动时会先把残留的 `sing-box` 和 `ProxyEnable` 清掉，这个自愈逻辑别删。
- `tls.insecure`、明文 ws 的节点能用但不安全，优先选带 TLS / REALITY 的。

## 许可

代码自用为主，随取随改，不提供任何可用性保证。节点数据、订阅链接不在仓库内，也不建议提交上来。
