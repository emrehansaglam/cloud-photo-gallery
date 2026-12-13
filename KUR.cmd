@echo off
cd /d "%~dp0"
powershell -NoExit -ExecutionPolicy Bypass -File scripts\setup-all.ps1
