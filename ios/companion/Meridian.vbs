' Meridian Desktop launcher (Windows). Double-click to start; Windows asks once for admin rights.
Option Explicit
Dim fso, sh, app, here, exe
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
here = fso.GetParentFolderName(WScript.ScriptFullName)
app = here & "\meridian_desktop.py"

exe = ""
If Found("pyw.exe") Then
  exe = "pyw.exe"
ElseIf Found("pythonw.exe") Then
  exe = "pythonw.exe"
End If

If exe = "" Then
  If MsgBox("Meridian needs Python 3 (free, from python.org)." & vbCrLf & vbCrLf & _
            "When installing, tick ""Add python.exe to PATH"". Then open Meridian again." & vbCrLf & vbCrLf & _
            "Open the download page now?", vbYesNo + vbExclamation, "Meridian") = vbYes Then
    sh.Run "https://www.python.org/downloads/windows/"
  End If
  WScript.Quit 1
End If

' meridian_desktop.py asks for admin rights itself (needed for the iPhone developer tunnel)
CreateObject("Shell.Application").ShellExecute exe, """" & app & """", here, "open", 1

Function Found(name)
  Dim r
  On Error Resume Next
  r = sh.Run("cmd /c where " & name & " >nul 2>nul", 0, True)
  Found = (Err.Number = 0 And r = 0)
  On Error GoTo 0
End Function
