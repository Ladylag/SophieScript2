@echo off
rem One-time setup on the Gaming PC: puts a "SophieScript2" shortcut on the
rem desktop (and in the Startup folder) that runs "Start SophieScript2.cmd".
setlocal
set DIR=%~dp0
powershell -NoProfile -Command ^
  "$s=(New-Object -ComObject WScript.Shell);" ^
  "foreach($p in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Startup'))){" ^
  "  $l=$s.CreateShortcut((Join-Path $p 'SophieScript2.lnk'));" ^
  "  $l.TargetPath='%DIR%Start SophieScript2.cmd';" ^
  "  $l.WorkingDirectory='%DIR%';" ^
  "  $l.WindowStyle=1; $l.Description='SophieScript2 rotation reader'; $l.Save() }"
echo Installed: SophieScript2 shortcut on the Desktop and in Startup.
pause
