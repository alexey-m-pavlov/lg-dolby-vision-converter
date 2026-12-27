# Запуск всех тестов репозитория одной командой.
# Запуск: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-AllTests.ps1

$ErrorActionPreference = 'Stop'

try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch { }

$psExe = (Get-Process -Id $PID).Path
$testScripts = @(
    'Test-FileEncodings.ps1',
    'Test-ConvertHelpers.ps1',
    'Test-InspectorHelpers.ps1',
    'Test-SyntheticMedia.ps1'
)

$failed = @()
foreach ($name in $testScripts) {
    $path = Join-Path $PSScriptRoot $name
    Write-Host ("=== {0} ===" -f $name) -ForegroundColor Cyan

    $oldPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $psExe -NoProfile -ExecutionPolicy Bypass -File $path
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $oldPreference
    }

    if ($code -ne 0) { $failed += $name }
}

if ($failed.Count -gt 0) {
    Write-Host ("FAILED: {0}" -f ($failed -join ', ')) -ForegroundColor Red
    exit 1
}

Write-Host 'All tests passed.' -ForegroundColor Green
exit 0
