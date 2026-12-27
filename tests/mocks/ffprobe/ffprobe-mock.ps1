# Mock ffprobe for DV tests: runs real ffprobe and injects a DOVI configuration record.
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

if (($allArgs -contains '-version') -or ($allArgs -contains '--version')) {
    Write-Output 'ffprobe version 9.1-mock Copyright (c) 2007-2026 the FFmpeg developers'
    exit 0
}

$realFfprobe = $env:GR_TEST_REAL_FFPROBE
if (-not $realFfprobe) {
    [Console]::Error.WriteLine('GR_TEST_REAL_FFPROBE is not set')
    exit 2
}

$oldPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    $rawLines = & $realFfprobe @allArgs 2>$null
    $exitCode = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $oldPreference
}

if ($exitCode -ne 0) { exit $exitCode }

$raw = (@($rawLines) | ForEach-Object { [string]$_ }) -join "`n"
if (-not $raw) { exit 0 }

$probe = $raw | ConvertFrom-Json

$targetFile = ''
for ($i = 0; $i -lt $allArgs.Count - 1; $i++) {
    if ($allArgs[$i] -eq '-i') {
        $targetFile = [string]$allArgs[$i + 1]
        break
    }
}

$inputFile = [string]$env:GR_TEST_FFPROBE_INPUT_FILE
$inputProfile = $env:GR_TEST_FFPROBE_INPUT_PROFILE
$outputProfile = $env:GR_TEST_FFPROBE_OUTPUT_PROFILE

$profile = $null
if ($targetFile -and $inputFile) {
    $targetFull = ''
    $inputFull = ''
    try { $targetFull = [IO.Path]::GetFullPath($targetFile) } catch { $targetFull = $targetFile }
    try { $inputFull = [IO.Path]::GetFullPath($inputFile) } catch { $inputFull = $inputFile }

    if ($targetFull -ieq $inputFull) {
        if ($inputProfile) { $profile = [int]$inputProfile }
    } elseif ($outputProfile) {
        $profile = [int]$outputProfile
    }
} elseif ($outputProfile) {
    $profile = [int]$outputProfile
}

if ($null -ne $profile) {
    $video = @($probe.streams | Where-Object {
        $_.codec_type -eq 'video' -and -not ($_.disposition -and $_.disposition.attached_pic -eq 1)
    }) | Select-Object -First 1

    if ($video) {
        $side = [pscustomobject]@{
            side_data_type                = 'DOVI configuration record'
            dv_version_major              = 1
            dv_version_minor              = 0
            dv_profile                    = $profile
            dv_level                      = 6
            rpu_present_flag              = 1
            el_present_flag               = 0
            bl_present_flag               = 1
            dv_bl_signal_compatibility_id = 1
        }
        $video | Add-Member -NotePropertyName side_data_list -NotePropertyValue @($side) -Force
    }
}

$json = $probe | ConvertTo-Json -Depth 20 -Compress
Write-Output $json
exit 0
