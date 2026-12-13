Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
Set sh = CreateObject("WScript.Shell")
sh.CurrentDirectory = dir
rc = sh.Run("""" & dir & "\xray.exe"" -c """ & dir & "\config.json""", 0, True)
WScript.Quit rc