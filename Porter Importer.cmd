@echo off
title Porter Importer
if not exist "%~dp0porter-importer.ps1" (
  echo.
  echo   porter-importer.ps1 is missing next to this file.
  echo   Extract the whole zip first: right-click it, Extract All, then start Porter Importer from the new folder.
  echo.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0porter-importer.ps1"
echo.
echo   Porter Importer is not running any more.
pause
