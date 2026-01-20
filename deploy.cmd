@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "Start-Process -FilePath powershell -Verb RunAs -Wait -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File','%~dp0deploy.ps1','-KeepOpen')"
set "exitCode=%errorlevel%"
echo.
echo ExitCode=%exitCode%
pause
exit /b %exitCode%
