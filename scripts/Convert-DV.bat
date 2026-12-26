@echo off
setlocal

if "%~1"=="" (
    echo Drag and drop an MKV file or a folder onto this .bat file.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass ^
  -File "%~dp0Convert-DolbyVisionMp4.ps1" ^
  -Path "%~1" ^
  -EmbedTextSubs ^
  -Force

set "RC=%ERRORLEVEL%"

echo.
if not "%RC%"=="0" echo Finished with errors. Error code: %RC%
pause
exit /b %RC%
