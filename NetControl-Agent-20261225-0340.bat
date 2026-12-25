@echo off
chcp 65001 >nul
title NetControl Agent
set "BASE=https://mohamed8elfalaky.github.io/netcontrol"
set "NC_LOG=%~dp0netcontrol-launcher.log"
set "PS1=%TEMP%\netcontrol-launcher-0340.ps1"
echo [1/3] Starting NetControl agent. This window stays open until you press a key.
echo [%DATE% %TIME%] bat: start>> "%NC_LOG%"
echo [2/3] Fetching the launcher script. If this line sits alone for a minute, the network is the problem.
echo [%DATE% %TIME%] bat: fetching launcher script>> "%NC_LOG%"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ProgressPreference='SilentlyContinue'; Invoke-WebRequest -Uri '%BASE%/agent-launcher-20261225-0340.ps1' -OutFile '%PS1%' -UseBasicParsing -TimeoutSec 60"
if errorlevel 1 goto fetchfailed
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%"
echo [%DATE% %TIME%] bat: launcher finished>> "%NC_LOG%"
goto done
:fetchfailed
echo [%DATE% %TIME%] bat: launcher script download failed>> "%NC_LOG%"
echo.
echo Could not download the launcher script. Check the internet, then run this file again.
echo.
:done
echo [3/3] NetControl finished. Log: %NC_LOG%
pause
