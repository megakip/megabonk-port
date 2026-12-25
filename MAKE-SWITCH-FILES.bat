@echo off
title Megabonk for Switch
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0builder\setup.ps1" %*
echo.
pause
