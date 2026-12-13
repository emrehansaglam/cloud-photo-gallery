@echo off
cd /d "%~dp0"
powershell -ExecutionPolicy Bypass -Command "& { .\scripts\task.ps1 *>&1 | Out-File -Encoding utf8 task-log.txt }"
