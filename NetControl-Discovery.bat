@echo off
setlocal
chcp 65001 >nul
title NetControl - Router check (read only)
set "BASE=https://mohamed8elfalaky.github.io/netcontrol"
set "SCRIPT=%~dp0netcontrol-20261225-0227.ps1"

echo.
echo   NetControl - read-only router check
echo   -----------------------------------
echo   Downloading the discovery tool ...

rem Always fetch a fresh copy, so an old or half-downloaded file can never be
rem reused. The version query string also bypasses any cached copy.
if exist "%SCRIPT%" del /f /q "%SCRIPT%" >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -Uri '%BASE%/netcontrol-20261225-0227.ps1' -OutFile '%SCRIPT%' -UseBasicParsing -TimeoutSec 120; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }"
if errorlevel 1 (
    echo.
    echo   Could not download the tool. Check the internet connection and try again.
    echo.
    pause
    exit /b 1
)
if not exist "%SCRIPT%" (
    echo.
    echo   The download did not save. Try again.
    echo.
    pause
    exit /b 1
)

rem Preflight: parse the script before running it, so a broken file reports a
rem sentence instead of a raw ParserError.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$errors=$null; $null=[System.Management.Automation.Language.Parser]::ParseFile('%SCRIPT%',[ref]$null,[ref]$errors); if ($errors -and $errors.Count -gt 0) { Write-Host ('line ' + $errors[0].Extent.StartLineNumber + ': ' + $errors[0].Message) -ForegroundColor Red; exit 1 }"
if errorlevel 1 (
    echo.
    echo   The tool could not start on this copy of Windows.
    echo   Send the line above back so it can be fixed.
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%"
if errorlevel 1 (
    echo.
    echo   Something went wrong. Send the text in this window back.
    echo.
    pause
)
endlocal
