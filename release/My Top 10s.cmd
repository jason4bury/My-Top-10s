@echo off
rem My Top 10s - double-click to start it.
rem Each time, this makes (or refreshes) the My Top 10s shortcut in this folder and in the Start menu,
rem then starts My Top 10s from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start My Top 10s without a console window.
rem The execution-policy bypass applies to My Top 10s's own run only; no Windows settings are changed.
rem If My Top 10s doesn't open, run   "My Top 10s.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0My-Top-10s.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-MyTop10sShortcut.ps1" -Launch
if errorlevel 1 pause
