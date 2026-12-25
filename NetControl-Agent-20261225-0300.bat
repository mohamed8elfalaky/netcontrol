@echo off
chcp 65001 >nul
title NetControl Agent
set "BASE=https://mohamed8elfalaky.github.io/netcontrol"
set "NC_LOG=%~dp0netcontrol-launcher.log"
set "ARGS=--serve --lan"
if defined NC_AGENT_ARGS set "ARGS=%NC_AGENT_ARGS%"
echo [1/3] Starting NetControl agent. This window stays open until you press a key.
echo [%DATE% %TIME%] bat: start>> "%NC_LOG%"
echo [2/3] Fetching the launcher script. If this line sits alone for a minute, the network is the problem.
echo [%DATE% %TIME%] bat: fetching launcher script>> "%NC_LOG%"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ProgressPreference='SilentlyContinue'; $s = Invoke-RestMethod -Uri '%BASE%/agent-launcher-20261225-0300.ps1' -UseBasicParsing -TimeoutSec 60; Invoke-Expression $s"
echo [%DATE% %TIME%] bat: powershell returned %ERRORLEVEL%>> "%NC_LOG%"
echo [3/3] NetControl finished. Log: %NC_LOG%
pause
