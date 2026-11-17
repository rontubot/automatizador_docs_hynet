@echo off
chcp 65001 >nul
title Hynet - Subir Actualizacion por SCP a VM Debian
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0desplegar_actualizacion_scp.ps1"
echo.
pause
