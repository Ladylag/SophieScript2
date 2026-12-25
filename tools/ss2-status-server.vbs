Set sh = CreateObject("WScript.Shell")
py = "C:\GooseTools\python\cpython-3.12.13-windows-x86_64-none\python.exe"
sh.CurrentDirectory = "C:\WoWScript\tools"
sh.Run """" & py & """ """ & sh.CurrentDirectory & "\status_server.py"" 8765", 0, False
