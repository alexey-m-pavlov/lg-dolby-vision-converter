# Проверка кодировок и переводов строк файлов репозитория.
# .ps1 должны быть UTF-8 with BOM с CRLF; .bat и .cmd — ASCII с CRLF.
# Запуск: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-FileEncodings.ps1

$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent $PSScriptRoot
$script:Passed = 0
$script:Failed = 0

function Test-Case {
    param([string]$Name, [scriptblock]$Body)

    try {
        & $Body
        $script:Passed++
        Write-Host ("PASS: {0}" -f $Name) -ForegroundColor Green
    } catch {
        $script:Failed++
        Write-Host ("FAIL: {0} — {1}" -f $Name, $_.Exception.Message) -ForegroundColor Red
    }
}

function Get-RepositoryFiles {
    param([string[]]$Extensions)

    $files = @(Get-ChildItem -LiteralPath $script:RepoRoot -Recurse -File -Force | Where-Object {
        $_.FullName -notmatch '[\\/]\.git[\\/]' -and ($Extensions -contains $_.Extension.ToLowerInvariant())
    } | Sort-Object FullName)
    return $files
}

function Get-RelativePath {
    param([string]$FullName)

    if ($FullName.StartsWith($script:RepoRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $FullName.Substring($script:RepoRoot.Length).TrimStart([char[]]@('\', '/'))
    }
    return $FullName
}

function Assert-Utf8Bom {
    param([System.IO.FileInfo]$File)

    $relative = Get-RelativePath -FullName $File.FullName
    $bytes = [System.IO.File]::ReadAllBytes($File.FullName)

    if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) {
        throw ("{0}: ожидается UTF-8 with BOM" -f $relative)
    }

    $strictUtf8 = [System.Text.Encoding]::GetEncoding(
        'utf-8',
        [System.Text.EncoderFallback]::ExceptionFallback,
        [System.Text.DecoderFallback]::ExceptionFallback
    )
    try {
        [void]$strictUtf8.GetString($bytes, 3, $bytes.Length - 3)
    } catch {
        throw ("{0}: некорректная последовательность UTF-8 ({1})" -f $relative, $_.Exception.Message)
    }

    for ($i = 0; $i -lt $bytes.Length; $i++) {
        if ($bytes[$i] -eq 0x0A -and ($i -eq 0 -or $bytes[$i - 1] -ne 0x0D)) {
            throw ("{0}: найден LF без CR в позиции {1}" -f $relative, $i)
        }
        if ($bytes[$i] -eq 0x0D -and ($i + 1 -ge $bytes.Length -or $bytes[$i + 1] -ne 0x0A)) {
            throw ("{0}: найден CR без LF в позиции {1}" -f $relative, $i)
        }
    }
}

function Assert-AsciiCrlf {
    param([System.IO.FileInfo]$File)

    $relative = Get-RelativePath -FullName $File.FullName
    $bytes = [System.IO.File]::ReadAllBytes($File.FullName)

    for ($i = 0; $i -lt $bytes.Length; $i++) {
        $value = $bytes[$i]
        if ($value -gt 0x7F) {
            throw ("{0}: найден не-ASCII байт 0x{1:X2} в позиции {2}" -f $relative, $value, $i)
        }
        if ($value -eq 0x0A -and ($i -eq 0 -or $bytes[$i - 1] -ne 0x0D)) {
            throw ("{0}: найден LF без CR в позиции {1}" -f $relative, $i)
        }
        if ($value -eq 0x0D -and ($i + 1 -ge $bytes.Length -or $bytes[$i + 1] -ne 0x0A)) {
            throw ("{0}: найден CR без LF в позиции {1}" -f $relative, $i)
        }
    }
}

$ps1Files = @(Get-RepositoryFiles -Extensions @('.ps1'))
$batchFiles = @(Get-RepositoryFiles -Extensions @('.bat', '.cmd'))

Test-Case 'В репозитории найдены .ps1 и .bat/.cmd файлы' {
    if ($ps1Files.Count -eq 0) { throw 'не найдено ни одного .ps1 файла' }
    if ($batchFiles.Count -eq 0) { throw 'не найдено ни одного .bat/.cmd файла' }
}

foreach ($file in $ps1Files) {
    $relative = Get-RelativePath -FullName $file.FullName
    Test-Case ("UTF-8 with BOM/CRLF: {0}" -f $relative) {
        Assert-Utf8Bom -File $file
    }
}

foreach ($file in $batchFiles) {
    $relative = Get-RelativePath -FullName $file.FullName
    Test-Case ("ASCII/CRLF: {0}" -f $relative) {
        Assert-AsciiCrlf -File $file
    }
}

if ($script:Failed -gt 0) {
    Write-Host ("FAILED: {0}, passed: {1}" -f $script:Failed, $script:Passed) -ForegroundColor Red
    exit 1
}

Write-Host ("All file format checks passed ({0})." -f $script:Passed) -ForegroundColor Green
exit 0
