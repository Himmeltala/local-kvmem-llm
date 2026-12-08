@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\kvmem-status.ps1" %*
call :hold %errorlevel%
exit /b %errorlevel%

:hold
echo %cmdcmdline% | find /i "%~nx0" >nul || exit /b %1
timeout /t 8 /nobreak >nul 2>&1
exit /b %1
