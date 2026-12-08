Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File """ & dir & "\GhostNotes.ps1"""
If WScript.Arguments.Count > 0 Then
    For Each arg In WScript.Arguments
        cmd = cmd & " " & arg
    Next
End If
sh.Run cmd, 0, False
