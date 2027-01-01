# Настройки PSScriptAnalyzer для Windows PowerShell 5.1.
@{
    Rules = @{
        # Проверка синтаксиса на совместимость с Windows PowerShell 5.1.
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1')
        }
        # Проверка команд и типов по профилю Windows PowerShell 5.1 на Windows 10.
        PSUseCompatibleCommands = @{
            Enable         = $true
            TargetProfiles = @('win-8_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework')
            # Команды Pester поставляются тестовым модулем, а не Windows PowerShell.
            IgnoreCommands = @(
                'Describe', 'Context', 'It',
                'BeforeDiscovery', 'BeforeAll', 'BeforeEach',
                'AfterAll', 'AfterEach',
                'Mock', 'Should',
                'New-PesterConfiguration', 'Invoke-Pester'
            )
        }
        PSUseCompatibleTypes = @{
            Enable         = $true
            TargetProfiles = @('win-8_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework')
        }
    }
    ExcludeRules = @(
        # Write-Host используется намеренно для цветного вывода CLI-скриптов и тестов.
        'PSAvoidUsingWriteHost'
        # Позиционные параметры в тестовых Assert-* упрощают и сокращают проверки.
        'PSAvoidUsingPositionalParameters'
        # Внутренние Parse-* функции и устоявшиеся имена helper-функций не меняем.
        'PSUseApprovedVerbs'
        'PSUseSingularNouns'
        # New-PreflightCheck создаёт объект, а Remove-OrphanedTempDirs управляется флагом -Force.
        'PSUseShouldProcessForStateChangingFunctions'
    )
}
