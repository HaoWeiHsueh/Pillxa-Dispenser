@echo off
setlocal
cd /d "%~dp0"
title Pillxa RX - PX07
if not exist ".venv\Scripts\python.exe" (
    python -m venv .venv || goto fail
)
".venv\Scripts\python.exe" -c "import winrt.windows.devices.bluetooth.genericattributeprofile, winrt.windows.devices.enumeration" 2>nul
if errorlevel 1 (
    ".venv\Scripts\python.exe" -m pip install -r requirements.txt || goto fail
)
".venv\Scripts\python.exe" -X utf8 rx.py
if not errorlevel 1 exit /b
:fail
pause
