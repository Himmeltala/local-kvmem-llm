@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\kvmem-start.ps1" -Bind lan %*
call :hold %errorlevel%
exit /b %errorlevel%

:hold
echo %cmdcmdline% | find /i "%~nx0" >nul || exit /b %1
if not "%1"=="0" pause
exit /b %1
