# Mock ffmpeg for DV tests: logs calls and drops dovi_rpu bsf for synthetic HEVC.
$ErrorActionPreference = 'Continue'

try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch { $null = $_ }

function ConvertFrom-MockCommandLine {
    param([string]$Line)

    $result = @()
    if (-not $Line) { return $result }
    $regex = [regex]'"([^"]*)"|(\S+)'
    foreach ($match in $regex.Matches($Line)) {
        if ($match.Groups[1].Success) { $result += $match.Groups[1].Value }
        else { $result += $match.Groups[2].Value }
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
