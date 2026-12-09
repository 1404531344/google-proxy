' 便携启动器：在本目录 / 常见位置寻找 pwsh，找不到就退回系统自带的 Windows PowerShell
' 双击本文件即可，不弹黑框

Set sh  = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

dir    = fso.GetParentFolderName(WScript.ScriptFullName)
script = dir & "\ProxyUI.ps1"

If Not fso.FileExists(script) Then
  MsgBox "找不到 ProxyUI.ps1，解压可能不完整。", 16, "谷歌代理"
  WScript.Quit
End If

exe = ""
cands = Array( _
  dir & "\pwsh.exe", _
  dir & "\bin\pwsh.exe", _
  sh.ExpandEnvironmentStrings("%ProgramFiles%") & "\PowerShell\7\pwsh.exe", _
  sh.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\Microsoft\WindowsApps\pwsh.exe")

For i = 0 To UBound(cands)
  If fso.FileExists(cands(i)) Then
    exe = cands(i)
    Exit For
  End If
Next

If exe = "" Then
  On Error Resume Next
  rc = sh.Run("pwsh.exe -NoProfile -Command ""exit 0""", 0, True)
  If Err.Number = 0 And rc = 0 Then exe = "pwsh.exe"
  Err.Clear
  On Error GoTo 0
End If

If exe = "" Then exe = "powershell.exe"

cmd = """" & exe & """ -NoProfile -STA -ExecutionPolicy Bypass -File """ & script & """"
sh.Run cmd, 0, False
