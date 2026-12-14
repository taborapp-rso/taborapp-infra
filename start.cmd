@echo off
rem Zazene TaborApp lokalno. Argumenti: compose ^| kind  [-Rebuild] [-NoBrowser]
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\start.ps1" %*
if "%~1"=="" pause
