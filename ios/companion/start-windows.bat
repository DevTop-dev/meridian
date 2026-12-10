@echo off
setlocal EnableExtensions
rem Meridian Companion launcher for Windows. Double-click it.
rem Asks for administrator rights (the device tunnel needs them), installs everything
rem into .venv, starts the tunnel in a second window and then the Companion.
cd /d "%~dp0"
set "MODE=%~1"
title Meridian Companion
chcp 65001 >nul
set PYTHONIOENCODING=utf-8

net session >nul 2>&1
if errorlevel 1 (
  echo Asking for administrator rights...
  if defined MODE (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '%MODE%' -Verb RunAs"
  ) else (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  )
  exit /b
)

echo ==============================================
echo    Meridian Companion  (Windows)
echo ==============================================
echo.

rem 1) Python
set "PY="
py -3 -c "import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)" >nul 2>&1 && set "PY=py -3"
if not defined PY python -c "import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)" >nul 2>&1 && set "PY=python"
if not defined PY (
  echo Python 3.9 or newer is needed. Opening python.org...
  echo IMPORTANT: in the installer tick "Add python.exe to PATH".
  start "" "https://www.python.org/downloads/windows/"
  echo Install it, then double-click this file again.
  pause
  exit /b 1
)

rem 2) Apple device driver (comes with the "Apple Devices" app or iTunes)
sc query state= all | findstr /i /c:"Apple Mobile Device" >nul
if errorlevel 1 (
  echo The Apple device driver was not found.
  echo Install the free "Apple Devices" app from the Microsoft Store, or iTunes.
  start "" "https://apps.microsoft.com/search?query=Apple%%20Devices"
  echo Then plug in the iPhone, tap Trust, and run this file again.
  pause
  exit /b 1
)

rem 3) Private environment + packages
set "VPY=%CD%\.venv\Scripts\python.exe"
if not exist "%VPY%" (
  echo Creating environment...
  %PY% -m venv .venv
  if errorlevel 1 ( echo Could not create the environment. & pause & exit /b 1 )
)
fc /b requirements.txt .venv\meridian-req.txt >nul 2>&1
if errorlevel 1 (
  echo Installing packages ^(first run takes a minute^)...
  "%VPY%" -m pip install --upgrade pip -q
  "%VPY%" -m pip install --only-binary=cryptography -r requirements.txt
  if errorlevel 1 ( echo Package install failed. & pause & exit /b 1 )
  copy /y requirements.txt .venv\meridian-req.txt >nul
)

if /i "%MODE%"=="pair" (
  echo.
  echo One-time pairing: plug in your iPhone/iPad with a cable and unlock it.
  "%VPY%" meridian_pair.py
  echo.
  pause
  exit /b 0
)

echo.
echo Plug in your iPhone/iPad with a cable, unlock it and tap Trust if asked.
echo Developer Mode must be on: Settings ^> Privacy ^& Security ^> Developer Mode.
echo.

rem 4) Device tunnel in its own window
call :tunnel_up
if errorlevel 1 (
  echo Starting the device tunnel ^(a second window opens - keep it open^)...
  start "Meridian device tunnel - keep open" "%VPY%" -m pymobiledevice3 remote tunneld
  for /l %%i in (1,1,30) do (
    call :tunnel_up && goto :tunnel_ok
    timeout /t 1 /nobreak >nul
  )
  echo The tunnel did not start. Check the tunnel window for the error.
  pause
  exit /b 1
)
:tunnel_ok
echo Device tunnel running.
echo If Windows Firewall asks about Python, allow it on Private networks.
echo.

rem 5) Companion
"%VPY%" meridian_companion.py
echo Companion stopped.
pause
exit /b 0

:tunnel_up
powershell -NoProfile -Command "try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 http://127.0.0.1:49151/ | Out-Null; exit 0 } catch { exit 1 }"
exit /b %errorlevel%
