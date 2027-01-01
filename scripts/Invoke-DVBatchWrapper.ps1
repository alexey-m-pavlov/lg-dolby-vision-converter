# Общая обёртка для Convert-DV.bat и Get-DV.bat.
# Разбирает пути и параметры, добавляет -Recurse для папок без дублирования
# и передаёт аргументы целевому PowerShell-скрипту.

$ErrorActionPreference = 'Stop'

function Split-CommandLineArguments {
    param([string]$Text)

    $result = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $result.ToArray()
    }

    $current = New-Object System.Text.StringBuilder
    $inQuotes = $false
    $hasToken = $false

    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text[$i]
        if ($ch -eq '"') {
            $inQuotes = -not $inQuotes
            $hasToken = $true
            continue
        }
        if (-not $inQuotes -and [char]::IsWhiteSpace($ch)) {
            if ($hasToken) {
                $result.Add($current.ToString())
                [void]$current.Clear()
                $hasToken = $false
            }
            continue
        }
        [void]$current.Append($ch)
        $hasToken = $true
    }

    if ($hasToken) {
        $result.Add($current.ToString())
    }
    return $result.ToArray()
}

$targetPath = $env:DV_WRAPPER_TARGET
if ([string]::IsNullOrEmpty($targetPath) -or -not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
    Write-Host ("Не найден целевой скрипт BAT-обёртки: {0}" -f $targetPath) -ForegroundColor Red
    exit 1
}

$pathArgs = New-Object System.Collections.Generic.List[string]
$extraArgs = New-Object System.Collections.Generic.List[string]
$seenOption = $false
$hasDirectory = $false

foreach ($rawArg in @($args)) {
    $arg = [string]$rawArg
    if (-not $seenOption -and $arg.StartsWith('-')) {
        $seenOption = $true
    }
    if ($seenOption) {
        $extraArgs.Add($arg)
    } else {
        $pathArgs.Add($arg)
        if (Test-Path -LiteralPath $arg -PathType Container) {
            $hasDirectory = $true
        }
    }
}

$envTokens = @(Split-CommandLineArguments -Text ([string]$env:DV_EXTRA_ARGS))
if ($pathArgs.Count -eq 0 -and $extraArgs.Count -eq 0 -and $envTokens.Count -eq 0) {
    Write-Host $env:DV_WRAPPER_USAGE
    Write-Host ("Or run: `"{0}`" [files or folders] [PowerShell options]" -f $env:DV_WRAPPER_NAME)
    Write-Host ("Extra options for drag-and-drop: set DV_EXTRA_ARGS={0}" -f $env:DV_WRAPPER_EXTRA_HINT)
    exit 1
}

$allOptions = @($extraArgs.ToArray()) + $envTokens
$hasRecurse = $false
foreach ($option in $allOptions) {
    if ($option -ieq '-Recurse' -or $option -ilike '-Recurse:*') {
        $hasRecurse = $true
        break
    }
}

$finalArgs = New-Object System.Collections.Generic.List[string]
foreach ($pathArg in $pathArgs) {
    $finalArgs.Add($pathArg)
}
if ($hasDirectory -and -not $hasRecurse) {
    $finalArgs.Add('-Recurse')
}
foreach ($option in $allOptions) {
    $finalArgs.Add($option)
}

# Отдельный процесс сохраняет разбор именованных параметров PowerShell-скрипта
$psExe = Join-Path $PSHOME 'powershell.exe'
$finalArgsArray = $finalArgs.ToArray()
& $psExe -NoProfile -ExecutionPolicy Bypass -File $targetPath @finalArgsArray
$exitCode = $LASTEXITCODE
if ($null -eq $exitCode) {
    $exitCode = 0
}
exit $exitCode
