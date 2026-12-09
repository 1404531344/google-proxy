Set sh = CreateObject("WScript.Shell")
pwsh = "D:\Tools\PowerShell7\pwsh.exe"
script = "D:\Tools\anti\ProxyUI.ps1"
cmd = """" & pwsh & """ -NoProfile -STA -ExecutionPolicy Bypass -File """ & script & """"
sh.Run cmd, 0, False
