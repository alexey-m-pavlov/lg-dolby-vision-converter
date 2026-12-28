@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem Drag and drop one or more MKV/MP4 files or folders onto this .bat file.
rem Options can be passed after paths, or via DV_EXTRA_ARGS for drag-and-drop.

set "SCRIPT_DIR=%~dp0"
set "SCRIPT_NAME=%~nx0"
set "PATHS="
set "EXTRA="
set "HAS_DIR="
set "SEEN_OPTION="

:parse_args
if "%~1"=="" goto args_done
if defined SEEN_OPTION goto add_extra
set "ARG=%~1"
if "%ARG:~0,1%"=="-" (
    set "SEEN_OPTION=1"
    goto add_extra
)
set "PATHS=%PATHS% "%~1""
if exist "%~1\" set "HAS_DIR=1"
shift
goto parse_args

:add_extra
set "EXTRA=%EXTRA% "%~1""
shift
goto parse_args

:args_done
if defined DV_EXTRA_ARGS set "EXTRA=%EXTRA% %DV_EXTRA_ARGS%"
if not defined PATHS if not defined EXTRA (
    echo Drag and drop one or more MKV/MP4 files or folders onto this .bat file.
    echo Or run: "%SCRIPT_NAME%" [files or folders] [PowerShell options]
    echo Extra options for drag-and-drop: set DV_EXTRA_ARGS=-Json -NoDoviTool
    pause
    exit /b 1
)
set "RECURSE_OPT="
if defined HAS_DIR set "RECURSE_OPT=-Recurse"

rem Run inspector via -File to preserve spaces in paths
powershell.exe -NoProfile -ExecutionPolicy Bypass ^
  -File "%SCRIPT_DIR%Get-DolbyVisionInfo.ps1" ^
  %PATHS% %RECURSE_OPT% %EXTRA%

rem Show errors and keep the window open
set "RC=%ERRORLEVEL%"

echo.
if not "%RC%"=="0" echo Finished with errors. Error code: %RC%
pause
exit /b %RC%
