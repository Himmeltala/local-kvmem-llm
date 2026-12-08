@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\kvmem-ui.ps1" -Bind lan %*
call :hold
exit /b %errorlevel%

:hold
echo %cmdcmdline% | find /i "%~nx0" >nul || exit /b 0
timeout /t 15 /nobreak >nul 2>&1
exit /b 0
