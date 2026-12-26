@echo off
setlocal

if "%~1"=="" (
    echo Drag and drop an MKV/MP4 file or a folder onto this .bat file.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass ^
  -File "%~dp0Get-DolbyVisionInfo.ps1" ^
  -Path "%~1"

set "RC=%ERRORLEVEL%"

echo.
if not "%RC%"=="0" echo Finished with errors. Error code: %RC%
pause
exit /b %RC%
