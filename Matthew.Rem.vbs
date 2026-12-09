' Matthew.Rem launcher - starts the PowerShell script with no console window
Set sh = CreateObject("WScript.Shell")
appDir = sh.ExpandEnvironmentStrings("%USERPROFILE%") & "\Matthew.Rem"
sh.Run "powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & appDir & "\Matthew.Rem.ps1""", 0, False
