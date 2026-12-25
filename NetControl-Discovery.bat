@echo off
setlocal
chcp 65001 >nul
title NetControl - Router check (read only)
set "BASE=https://mohamed8elfalaky.github.io/netcontrol"
set "SCRIPT=%~dp0netcontrol.ps1"

if not exist "%SCRIPT%" (
    echo.
    echo   Downloading the discovery tool ...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -Uri '%BASE%/netcontrol.ps1' -OutFile '%SCRIPT%' -UseBasicParsing -TimeoutSec 120; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }"
    if errorlevel 1 (
        echo.
        echo   Could not download the tool. Check the internet connection and try again.
        echo.
        pause
        exit /b 1
    )
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%"
if errorlevel 1 (
    echo.
    echo   Something went wrong. Send the text in this window back.
    echo.
    pause
)
endlocal
