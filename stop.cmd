@echo off
rem Ustavi TaborApp (docker compose in gruco kind); podatki ostanejo. Argument: -QuitDocker
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\stop.ps1" %*
if "%~1"=="" pause
