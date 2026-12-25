@echo off
rem Start the SophieScript2 reader (Prot Warrior rotation).
rem Clicking this (or the Desktop shortcut) RESTARTS the reader: any other
rem copy is stopped first, so there is only ever one instance.
rem It pulls the latest addon + reader from GitHub first, then runs.
rem Leave this window open while you play; close it (or Ctrl+C) to stop.
title SophieScript2 reader
cd /d "%~dp0"
set PYTHONIOENCODING=utf-8
set PYTHONUTF8=1

set PY=python
where python >nul 2>nul || set PY=C:\Users\ladyl\.pyenv\pyenv-win\versions\3.13.2\python.exe

"%PY%" launch.py %*
echo.
echo reader stopped.
pause
