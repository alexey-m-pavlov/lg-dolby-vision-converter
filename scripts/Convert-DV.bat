@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem Drag and drop one or more MKV files or folders onto this .bat file.
rem Options can be passed after paths, or via DV_EXTRA_ARGS for drag-and-drop.
rem Set DV_NO_PAUSE=1 to skip pause (for automation).

set "SCRIPT_DIR=%~dp0"
set "DV_WRAPPER_NAME=%~nx0"
set "DV_WRAPPER_TARGET=%SCRIPT_DIR%Convert-DolbyVisionMp4.ps1"
set "DV_WRAPPER_USAGE=Drag and drop one or more MKV files or folders onto this .bat file."
set "DV_WRAPPER_EXTRA_HINT=-Audio Copy -Force"

powershell.exe -NoProfile -ExecutionPolicy Bypass ^
  -File "%SCRIPT_DIR%Invoke-DVBatchWrapper.ps1" %*

rem Show errors and keep the window open
set "RC=%ERRORLEVEL%"

echo.
if not "%RC%"=="0" echo Finished with errors. Error code: %RC%
if not defined DV_NO_PAUSE pause
exit /b %RC%
