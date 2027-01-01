# Запуск Pester-тестов репозитория одной командой.
# Запуск: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-AllTests.ps1
# Можно выбрать теги: .\tests\Run-AllTests.ps1 -Tag Unit

param(
    [string[]]$Tag = @()
)

$ErrorActionPreference = 'Stop'

try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch { $null = $_ }

# Версия должна совпадать с CI и документацией.
$pinnedPesterVersion = '6.3.0'

$module = Get-Module -ListAvailable -Name Pester |
    Where-Object { $_.Version -eq [version]$pinnedPesterVersion } |
    Select-Object -First 1
if (-not $module) {
    Write-Host ("Pester {0} не установлен." -f $pinnedPesterVersion) -ForegroundColor Red
    Write-Host ("Установите: Install-Module -Name Pester -RequiredVersion {0} -Scope CurrentUser -Force -SkipPublisherCheck" -f $pinnedPesterVersion)
    exit 1
}

Import-Module -Name Pester -RequiredVersion $pinnedPesterVersion -Force

$config = New-PesterConfiguration
$config.Run.Path = @($PSScriptRoot)
$config.Run.PassThru = $true
$config.Run.Exit = $false
$config.Output.Verbosity = 'Detailed'
$config.Output.CIFormat = 'Auto'
if ($Tag.Count -gt 0) {
    $config.Filter.Tag = $Tag
}

$result = Invoke-Pester -Configuration $config
if ($null -eq $result -or $result.FailedCount -gt 0) {
    exit 1
}

Write-Host 'All tests passed.' -ForegroundColor Green
exit 0
