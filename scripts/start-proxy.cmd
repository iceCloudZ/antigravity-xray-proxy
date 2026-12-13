@echo off
setlocal
set HTTP_PORT=%1
if "%HTTP_PORT%"=="" set HTTP_PORT=7890
netstat -ano -p tcp | findstr /R /C:"127\.0\.0\.1:%HTTP_PORT% .*LISTENING" >nul
if %errorlevel%==0 (
  echo Xray proxy already running on 127.0.0.1:%HTTP_PORT%
  exit /b 0
)
start "" /min "%~dp0xray.exe" -c "%~dp0config.json"
