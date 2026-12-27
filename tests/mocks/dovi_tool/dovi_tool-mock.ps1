# Mock dovi_tool for DV tests: reports a version and copies HEVC for convert.
$ErrorActionPreference = 'Continue'

try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch { }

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
        } catch { }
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
    } catch { }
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

if ($allArgs -contains 'extract-rpu') {
    exit 1
}

exit 0
