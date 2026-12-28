' VanaLogs auto-upload launcher: runs Upload-VanaLogs.ps1 hidden.
' Launched by the addon at fight end / on //vana upload. No window,
' no focus steal; result lands in data\upload_status.txt.
Dim shell, fso, dir
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
shell.Run "powershell -NoProfile -ExecutionPolicy Bypass -File """ & _
    dir & "\Upload-VanaLogs.ps1""", 0, False
