@echo off
setlocal enabledelayedexpansion
chcp 65001 >nul
title NetControl - Router agent (read only)
set "BASE=https://mohamed8elfalaky.github.io/netcontrol"
set "BUILD=20261225-0240"
set "ZIP=%TEMP%\netcontrol-agent-%BUILD%.zip"
set "ROOT=%LOCALAPPDATA%\NetControl\agent-%BUILD%"

echo.
echo   NetControl - router agent (read only)
echo   -------------------------------------
echo   [1/3] Downloading the agent ...

if exist "%ZIP%" del /f /q "%ZIP%" >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -Uri '%BASE%/netcontrol-agent-%BUILD%.zip' -OutFile '%ZIP%' -UseBasicParsing -TimeoutSec 180; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }"
if errorlevel 1 (
    echo.
    echo   Could not download the agent. Check the internet connection and try again.
    pause
    exit /b 1
)

echo   [2/3] Unpacking ...
if exist "%ROOT%" rmdir /s /q "%ROOT%" >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "Expand-Archive -Path '%ZIP%' -DestinationPath '%ROOT%' -Force"
if not exist "%ROOT%\netcontrol\agent.py" (
    echo.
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
    echo.
    echo   Python is not available on this machine.
    echo   Install the free Microsoft build (Python 3.12) and run this file again.
    pause
    exit /b 1
)

for /f "delims=" %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmm"') do set "STAMP=%%i"
set "REPORT=%~dp0netcontrol-devices-%COMPUTERNAME%-%STAMP%.json"

pushd "%ROOT%"
%PY% -m netcontrol.agent --once --report "%REPORT%" --db "%ROOT%\agent.db"
set "RC=%ERRORLEVEL%"
popd

echo.
if exist "%REPORT%" (
    echo   The report is here:
    echo   %REPORT%
    echo.
    echo   Send that file back.
) else (
    echo   The agent did not produce a report. Send the text in this window back.
)
echo.
pause
endlocal
