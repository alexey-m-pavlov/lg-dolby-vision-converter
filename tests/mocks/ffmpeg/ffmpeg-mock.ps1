# Mock ffmpeg for DV tests: logs calls and drops dovi_rpu bsf for synthetic HEVC.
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

$logPath = $env:GR_TEST_FFMPEG_LOG
if ($logPath) {
    try {
        [IO.File]::AppendAllText($logPath, (($allArgs -join ' ') + "`r`n"), [Text.Encoding]::UTF8)
    } catch { $null = $_ }
}

if ($env:GR_TEST_FFMPEG_FAIL -eq '1' -and ($allArgs -notcontains '-version') -and ($allArgs -notcontains '--version')) {
    if ($allArgs.Count -gt 0) {
        $failOutput = [string]$allArgs[$allArgs.Count - 1]
        if ($failOutput -and -not $failOutput.StartsWith('-')) {
            try {
                [IO.File]::WriteAllText($failOutput, 'partial-mock-output', [Text.Encoding]::ASCII)
            } catch { $null = $_ }
        }
    }
    [Console]::Error.WriteLine('ffmpeg mock: simulated failure')
    exit 1
}

$realFfmpeg = $env:GR_TEST_REAL_FFMPEG
if (-not $realFfmpeg) {
    [Console]::Error.WriteLine('GR_TEST_REAL_FFMPEG is not set')
    exit 2
}

$filtered = @()
for ($i = 0; $i -lt $allArgs.Count; $i++) {
    if ($allArgs[$i] -eq '-bsf:v' -and ($i + 1) -lt $allArgs.Count -and $allArgs[$i + 1] -eq 'dovi_rpu=compression=none') {
        $i++
        continue
    }
    $filtered += $allArgs[$i]
}

& $realFfmpeg @filtered
exit $LASTEXITCODE
