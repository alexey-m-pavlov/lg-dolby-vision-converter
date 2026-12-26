@echo off
setlocal

rem Require a dropped file or folder
if "%~1"=="" (
    echo Drag and drop an MKV/MP4 file or a folder onto this .bat file.
    pause
    exit /b 1
)

rem Run inspector via -File to preserve spaces in paths
powershell.exe -NoProfile -ExecutionPolicy Bypass ^
  -File "%~dp0Get-DolbyVisionInfo.ps1" ^
  -Path "%~1"

rem Show errors and keep the window open
set "RC=%ERRORLEVEL%"

echo.
if not "%RC%"=="0" echo Finished with errors. Error code: %RC%
pause
exit /b %RC%
