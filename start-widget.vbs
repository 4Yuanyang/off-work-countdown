' 下班倒计时 · 启动器
' 用 wscript 启动，避免弹出 PowerShell 黑框。
Option Explicit

Dim fso, shell, scriptDir, scriptPath
Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")

scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
scriptPath = fso.BuildPath(scriptDir, "offwork-countdown.ps1")

If Not fso.FileExists(scriptPath) Then
  MsgBox "找不到 offwork-countdown.ps1，请确认它和本文件在同一个文件夹。", 16, "下班倒计时"
  WScript.Quit 1
End If

shell.Run "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & scriptPath & """", 0, False
