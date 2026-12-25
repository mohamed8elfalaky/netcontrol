@echo off
chcp 65001 >nul
title NetControl Agent
set "BASE=https://mohamed8elfalaky.github.io/netcontrol"
set "NC_LOG=%~dp0netcontrol-launcher.log"
echo Starting NetControl agent. This window stays open until you press a key.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = Invoke-RestMethod -Uri '%BASE%/agent-launcher-20261225-0255.ps1' -UseBasicParsing; Invoke-Expression $s"
echo.
echo NetControl finished. Send the log if anything went wrong: %NC_LOG%
pause
