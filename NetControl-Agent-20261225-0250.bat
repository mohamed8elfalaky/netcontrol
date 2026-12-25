@echo off
setlocal enabledelayedexpansion
chcp 65001 >nul
title NetControl - Router agent
set "BASE=https://mohamed8elfalaky.github.io/netcontrol"
set "BUILD=20261225-0250"
set "ZIP=%TEMP%\netcontrol-agent-%BUILD%.zip"
set "ROOT=%LOCALAPPDATA%\NetControl\agent-%BUILD%"

echo.
echo   NetControl - router agent
echo   -------------------------
echo   [1/3] Downloading ...
if exist "%ZIP%" del /f /q "%ZIP%" >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -Uri '%BASE%/netcontrol-agent-%BUILD%.zip' -OutFile '%ZIP%' -UseBasicParsing -TimeoutSec 180; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }"
if errorlevel 1 (
    echo   Could not download the agent. Check the internet connection and try again.
    pause
    exit /b 1
)

echo   [2/3] Unpacking ...
if exist "%ROOT%" rmdir /s /q "%ROOT%" >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "Expand-Archive -Path '%ZIP%' -DestinationPath '%ROOT%' -Force"
if not exist "%ROOT%\netcontrol\agent.py" (
    echo   The download did not unpack. Try again.
    pause
    exit /b 1
)

echo   [3/3] Checking Python ...
set "PY="
py -3 -c "import sys" >nul 2>&1
if not errorlevel 1 set "PY=py -3"
if not defined PY (
    python -c "import sys" >nul 2>&1
    if not errorlevel 1 set "PY=python"
)
if not defined PY (
    python3 -c "import sys" >nul 2>&1
    if not errorlevel 1 set "PY=python3"
)
if not defined PY (
    echo   Python is not available on this machine.
    echo   Install the free Microsoft build (Python 3.12) and run this file again.
    pause
    exit /b 1
)

echo.
echo   Opening the agent page. Keep this window open.
echo   The page also works from your phone on the same Wi-Fi: the address is printed below.
echo.
pushd "%ROOT%"
%PY% -m netcontrol.agent --serve --lan --db "%ROOT%\agent.db"
popd
echo.
echo   The agent stopped.
pause
endlocal
