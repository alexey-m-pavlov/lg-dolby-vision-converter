# Проверка кодировок и переводов строк файлов репозитория.
# .ps1 и .psm1 должны быть UTF-8 with BOM с CRLF; .bat и .cmd — ASCII с CRLF.

BeforeDiscovery {
    $repoRoot = Split-Path -Parent $PSScriptRoot

    function Get-DiscoveryRelativePath {
        param([string]$FullName)

        if ($FullName.StartsWith($repoRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $FullName.Substring($repoRoot.Length).TrimStart([char[]]@('\', '/'))
        }
        return $FullName
    }

    $ps1Files = @(Get-ChildItem -LiteralPath $repoRoot -Recurse -File -Force | Where-Object {
        $_.FullName -notmatch '[\\/]\.git[\\/]' -and @('.ps1', '.psm1') -contains $_.Extension.ToLowerInvariant()
    } | Sort-Object FullName)
    $batchFiles = @(Get-ChildItem -LiteralPath $repoRoot -Recurse -File -Force | Where-Object {
        $_.FullName -notmatch '[\\/]\.git[\\/]' -and @('.bat', '.cmd') -contains $_.Extension.ToLowerInvariant()
    } | Sort-Object FullName)

    $script:EncodingCases = @()
    foreach ($file in $ps1Files) {
        $script:EncodingCases += @{
            Kind     = 'UTF-8 with BOM/CRLF'
            FullName = $file.FullName
            Relative = (Get-DiscoveryRelativePath -FullName $file.FullName)
        }
    }
    foreach ($file in $batchFiles) {
        $script:EncodingCases += @{
            Kind     = 'ASCII/CRLF'
            FullName = $file.FullName
            Relative = (Get-DiscoveryRelativePath -FullName $file.FullName)
        }
    }
}

Describe 'Кодировки и переводы строк файлов репозитория' -Tag Unit {
    BeforeAll {
        $script:RepoRoot = Split-Path -Parent $PSScriptRoot

        function Get-RepositoryFiles {
            param([string[]]$Extensions)

            $files = @(Get-ChildItem -LiteralPath $script:RepoRoot -Recurse -File -Force | Where-Object {
                $_.FullName -notmatch '[\\/]\.git[\\/]' -and ($Extensions -contains $_.Extension.ToLowerInvariant())
            } | Sort-Object FullName)
            return $files
        }

        function Get-Utf8BomViolation {
            param([string]$FullName, [string]$Relative)

            $bytes = [System.IO.File]::ReadAllBytes($FullName)
            if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) {
                return ("{0}: ожидается UTF-8 with BOM" -f $Relative)
            }

            $strictUtf8 = [System.Text.Encoding]::GetEncoding(
                'utf-8',
                [System.Text.EncoderFallback]::ExceptionFallback,
                [System.Text.DecoderFallback]::ExceptionFallback
            )
            try {
                [void]$strictUtf8.GetString($bytes, 3, $bytes.Length - 3)
            } catch {
                return ("{0}: некорректная последовательность UTF-8 ({1})" -f $Relative, $_.Exception.Message)
            }

            for ($i = 0; $i -lt $bytes.Length; $i++) {
                if ($bytes[$i] -eq 0x0A -and ($i -eq 0 -or $bytes[$i - 1] -ne 0x0D)) {
                    return ("{0}: найден LF без CR в позиции {1}" -f $Relative, $i)
                }
                if ($bytes[$i] -eq 0x0D -and ($i + 1 -ge $bytes.Length -or $bytes[$i + 1] -ne 0x0A)) {
                    return ("{0}: найден CR без LF в позиции {1}" -f $Relative, $i)
                }
            }
            return $null
        }

        function Get-AsciiCrlfViolation {
            param([string]$FullName, [string]$Relative)

            $bytes = [System.IO.File]::ReadAllBytes($FullName)
            for ($i = 0; $i -lt $bytes.Length; $i++) {
                $value = $bytes[$i]
                if ($value -gt 0x7F) {
                    return ("{0}: найден не-ASCII байт 0x{1:X2} в позиции {2}" -f $Relative, $value, $i)
                }
                if ($value -eq 0x0A -and ($i -eq 0 -or $bytes[$i - 1] -ne 0x0D)) {
                    return ("{0}: найден LF без CR в позиции {1}" -f $Relative, $i)
                }
                if ($value -eq 0x0D -and ($i + 1 -ge $bytes.Length -or $bytes[$i + 1] -ne 0x0A)) {
                    return ("{0}: найден CR без LF в позиции {1}" -f $Relative, $i)
                }
            }
            return $null
        }
    }

    It 'В репозитории найдены .ps1/.psm1 и .bat/.cmd файлы' {
        @(Get-RepositoryFiles -Extensions @('.ps1', '.psm1')).Count | Should -BeGreaterThan 0 -Because 'не найдено ни одного .ps1/.psm1 файла'
        @(Get-RepositoryFiles -Extensions @('.bat', '.cmd')).Count | Should -BeGreaterThan 0 -Because 'не найдено ни одного .bat/.cmd файла'
    }

    It '<Kind>: <Relative>' -TestCases $script:EncodingCases {
        param($Kind, $FullName, $Relative)

        if ($Kind -eq 'UTF-8 with BOM/CRLF') {
            Get-Utf8BomViolation -FullName $FullName -Relative $Relative | Should -BeNullOrEmpty
        } else {
            Get-AsciiCrlfViolation -FullName $FullName -Relative $Relative | Should -BeNullOrEmpty
        }
    }
}
