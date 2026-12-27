@echo off
if defined GR_TEST_MOCK_ARGS_FILE (
    > "%GR_TEST_MOCK_ARGS_FILE%" echo(%*
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0dovi_tool-mock.ps1"
exit /b %ERRORLEVEL%
