# Mock dovi_tool for DV tests: reports a version and copies HEVC for convert.
$ErrorActionPreference = 'Continue'

try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch { $null = $_ }

function ConvertFrom-MockCommandLine {
    param([string]$Line)

    $result = @()
    if (-not $Line) { return $result }
    $current = New-Object System.Text.StringBuilder
    $inQuotes = $false
    $hasToken = $false
    $i = 0
    while ($i -lt $Line.Length) {
        $ch = $Line[$i]
        if ($ch -eq '\') {
            $slashCount = 0
            while ($i -lt $Line.Length -and $Line[$i] -eq '\') {
                $slashCount++
                $i++
            }
            if ($i -lt $Line.Length -and $Line[$i] -eq '"') {
                for ($j = 0; $j -lt [Math]::Floor($slashCount / 2); $j++) {
                    [void]$current.Append('\')
                }
                if ($slashCount % 2 -eq 1) {
                    [void]$current.Append('"')
                    $hasToken = $true
                    $i++
                }
                continue
            }
            for ($j = 0; $j -lt $slashCount; $j++) {
                [void]$current.Append('\')
            }
            $hasToken = $true
            continue
        }
        if ($ch -eq '"') {
            if ($inQuotes -and ($i + 1) -lt $Line.Length -and $Line[$i + 1] -eq '"') {
                [void]$current.Append('"')
                $i += 2
                $hasToken = $true
                continue
            }
            $inQuotes = -not $inQuotes
            $hasToken = $true
            $i++
            continue
        }
        if ([char]::IsWhiteSpace($ch) -and -not $inQuotes) {
            if ($hasToken -or $current.Length -gt 0) {
                $result += $current.ToString()
                [void]$current.Clear()
                $hasToken = $false
            }
            $i++
            continue
        }
        [void]$current.Append($ch)
        $hasToken = $true
        $i++
    }
    if ($hasToken -or $current.Length -gt 0) {
        $result += $current.ToString()
    }
    return $result
}

function Get-MockArgs {
    $argsFile = $env:GR_TEST_MOCK_ARGS_FILE
    if ($argsFile -and (Test-Path -LiteralPath $argsFile)) {
        try {
            $line = [IO.File]::ReadAllText($argsFile, [Text.Encoding]::Default)
            return @(ConvertFrom-MockCommandLine ($line.TrimEnd([char[]]@("`r", "`n"))))
        } catch { $null = $_ }
    }
    return @($args)
}

$allArgs = @(Get-MockArgs)

if (($allArgs -contains '--version') -or ($allArgs -contains '-V')) {
    Write-Output 'dovi_tool 2.3.5-mock'
    exit 0
}

$logPath = $env:GR_TEST_DOVI_LOG
if ($logPath) {
    try {
        [IO.File]::AppendAllText($logPath, (($allArgs -join ' ') + "`r`n"), [Text.Encoding]::UTF8)
    } catch { $null = $_ }
}

if ($allArgs -contains 'convert') {
    $inputPath = ''
    $outputPath = ''
    for ($i = 0; $i -lt $allArgs.Count - 1; $i++) {
        if ($allArgs[$i] -eq '-i') { $inputPath = [string]$allArgs[$i + 1] }
        if ($allArgs[$i] -eq '-o') { $outputPath = [string]$allArgs[$i + 1] }
    }
    if (-not $inputPath -or -not $outputPath) {
        [Console]::Error.WriteLine('dovi_tool mock: missing -i or -o for convert')
        exit 2
    }
    Copy-Item -LiteralPath $inputPath -Destination $outputPath -Force
    exit 0
}

$mode = [string]$env:GR_TEST_DOVI_MODE

if ($allArgs -contains 'extract-rpu' -or $allArgs -contains 'info') {
    if ($mode -eq 'timeout') {
        Start-Sleep -Seconds 5
        exit 0
    }

    if ($allArgs -contains 'extract-rpu') {
        if ($mode -eq 'error') {
            [Console]::Error.WriteLine('dovi_tool mock: simulated extract error')
            exit 2
        }
        if ($mode -eq 'parse_failed' -or $mode -eq 'rpu') {
            $rpuPath = ''
            for ($i = 0; $i -lt $allArgs.Count - 1; $i++) {
                if ($allArgs[$i] -eq '-o') { $rpuPath = [string]$allArgs[$i + 1] }
            }
            if (-not $rpuPath) { exit 2 }
            [IO.File]::WriteAllText($rpuPath, 'mock-rpu', [Text.Encoding]::ASCII)
            exit 0
        }
        [Console]::Error.WriteLine('No RPU was found in input file')
        exit 1
    }

    if ($mode -eq 'parse_failed') {
        Write-Output 'not a json output'
        exit 0
    }
    if ($mode -eq 'rpu') {
        $rpuProfile = 8
        if ($env:GR_TEST_DOVI_RPU_PROFILE) { $rpuProfile = [int]$env:GR_TEST_DOVI_RPU_PROFILE }
        Write-Output ("{{ `"dovi_profile`": {0} }}" -f $rpuProfile)
        exit 0
    }
    exit 0
}

exit 0
