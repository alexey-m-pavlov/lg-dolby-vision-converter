# Pester-тесты вспомогательных функций инспектора Get-DolbyVisionInfo.ps1.
# Интеграционные проверки инспектора находятся в SyntheticMedia.Tests.ps1.

Describe 'Get-DolbyVisionInfo helpers' -Tag Unit {
    BeforeAll {
        $scriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts\Get-DolbyVisionInfo.ps1'
        . $scriptPath -Path 'unused'

        function New-DvInfoForTest {
            param(
                [bool]$HasDv = $true,
                $DvProfile = 8,
                [string]$ProfileLabel = '8.1',
                [string]$ContainerKind = 'MP4',
                [string]$CodecTag = 'dvh1',
                [bool]$HasConfigRecord = $true,
                [bool]$ConfigValid = $true,
                [bool]$CheckIncomplete = $false,
                [string]$DetectionStatus = ''
            )

            if (-not $DetectionStatus) {
                if ($HasDv) {
                    $DetectionStatus = 'found'
                } elseif ($CheckIncomplete) {
                    $DetectionStatus = 'timeout'
                } else {
                    $DetectionStatus = 'not_found'
                }
            }

            return [pscustomobject]@{
                HasDv           = $HasDv
                Profile         = $DvProfile
                ProfileLabel    = $ProfileLabel
                Level           = 6
                BlPresent       = 1
                ElPresent       = 0
                RpuPresent      = 1
                BlCompat        = 1
                HasConfigRecord = $HasConfigRecord
                ConfigValid     = $ConfigValid
                CodecTag        = $CodecTag
                ContainerKind   = $ContainerKind
                Source          = 'test'
                FallbackStatus  = ''
                DetectionStatus = $DetectionStatus
                CheckIncomplete = $CheckIncomplete
            }
        }

        $script:DoviMock = Join-Path (Join-Path (Join-Path $PSScriptRoot 'mocks') 'dovi_tool') 'dovi_tool.cmd'
        $script:FfprobeMock = Join-Path (Join-Path (Join-Path $PSScriptRoot 'mocks') 'ffprobe') 'ffprobe.cmd'
    }

    Context 'Разбор данных Dolby Vision' {
        It 'ConvertFrom-DoviInfoJson извлекает dovi_profile из JSON-вывода dovi_tool' {
            $text = "Parsing RPU file...`n{`n  `"dovi_profile`": 8,`n  `"header`": { `"rpu_type`": 2 }`n}"
            ConvertFrom-DoviInfoJson $text | Should -Be 8 -Because 'профиль из JSON с префиксом'

            $profile5 = '{ "dovi_profile": 5 }'
            ConvertFrom-DoviInfoJson $profile5 | Should -Be 5 -Because 'профиль из чистого JSON'

            ConvertFrom-DoviInfoJson '' | Should -BeNullOrEmpty -Because 'пустой вывод не разбирается'
            ConvertFrom-DoviInfoJson 'Profile: 8' | Should -BeNullOrEmpty -Because 'текстовый вывод без JSON не разбирается'
            ConvertFrom-DoviInfoJson '{ broken json }' | Should -BeNullOrEmpty -Because 'битый JSON не разбирается'
            ConvertFrom-DoviInfoJson '{ "header": {} }' | Should -BeNullOrEmpty -Because 'JSON без dovi_profile не разбирается'
        }

        It 'Test-DvConfigValid проверяет профиль и версию DOVI configuration record' {
            $valid = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_version_major = 1; dv_profile = 8 }
            $validNoVersion = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_profile = 5 }
            $noProfile = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_version_major = 1 }
            $badVersion = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_version_major = 0; dv_profile = 8 }
            $zeroProfile = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_version_major = 1; dv_profile = 0 }

            Test-DvConfigValid $valid | Should -BeTrue -Because 'корректная запись с профилем 8'
            Test-DvConfigValid $validNoVersion | Should -BeTrue -Because 'запись без версии, но с профилем'
            Test-DvConfigValid $noProfile | Should -BeFalse -Because 'запись без профиля некорректна'
            Test-DvConfigValid $badVersion | Should -BeFalse -Because 'нулевая версия некорректна'
            Test-DvConfigValid $zeroProfile | Should -BeFalse -Because 'нулевой профиль некорректен'
            Test-DvConfigValid $null | Should -BeFalse -Because 'отсутствующая запись некорректна'
        }

        It 'Get-ContainerKind различает MKV, MP4 и MOV' {
            Get-ContainerKind -FormatName 'matroska,webm' -File 'movie.mkv' | Should -Be 'MKV' -Because 'MKV'
            Get-ContainerKind -FormatName 'mov,mp4,m4a,3gp,3g2,mj2' -File 'movie.mp4' | Should -Be 'MP4' -Because 'MP4'
            Get-ContainerKind -FormatName 'mov,mp4,m4a,3gp,3g2,mj2' -File 'movie.mov' | Should -Be 'MOV' -Because 'MOV'
        }

        It 'Get-DvInfo читает DOVI config и не запускает fallback для MP4' {
            $side = [pscustomobject]@{
                side_data_type                = 'DOVI configuration record'
                dv_version_major              = 1
                dv_profile                    = 8
                dv_level                      = 6
                bl_present_flag               = 1
                el_present_flag               = 0
                rpu_present_flag              = 1
                dv_bl_signal_compatibility_id = 1
            }
            $video = [pscustomobject]@{
                codec_name       = 'hevc'
                codec_tag_string = '[0][0][0][0]'
                side_data_list   = @($side)
            }

            $info = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' -NoDoviTool $true
            $info.HasDv | Should -BeTrue -Because 'DV должен определяться по side_data'
            $info.Profile | Should -Be 8 -Because 'профиль из side_data'
            $info.ProfileLabel | Should -Be '8.1' -Because 'подпись профиля'
            $info.HasConfigRecord | Should -BeTrue -Because 'запись конфигурации присутствует'
            $info.ConfigValid | Should -BeTrue -Because 'запись конфигурации корректна'
            $info.ContainerKind | Should -Be 'MKV' -Because 'тип контейнера'
            $info.DetectionStatus | Should -Be 'found' -Because 'статус определения из side_data'
            $info.CheckIncomplete | Should -BeFalse -Because 'проверка по side_data полная'

            $mp4Video = [pscustomobject]@{
                codec_name       = 'hevc'
                codec_tag_string = 'dvh1'
                side_data_list   = @()
            }
            $mp4Info = Get-DvInfo -Video $mp4Video -File 'movie.mp4' -FormatName 'mov,mp4,m4a,3gp,3g2,mj2'
            $mp4Info.HasDv | Should -BeTrue -Because 'DV-тег без записи конфигурации считается признаком DV'
            $mp4Info.Profile | Should -BeNullOrEmpty -Because 'профиль без DOVI config неизвестен'
            $mp4Info.HasConfigRecord | Should -BeFalse -Because 'DOVI config отсутствует'
            $mp4Info.FallbackStatus | Should -Be 'not_applicable' -Because 'fallback для MP4 не запускается'

            $plainMp4 = [pscustomobject]@{
                codec_name       = 'hevc'
                codec_tag_string = 'hvc1'
                side_data_list   = @()
            }
            $plainInfo = Get-DvInfo -Video $plainMp4 -File 'movie.mp4' -FormatName 'mov,mp4,m4a,3gp,3g2,mj2'
            $plainInfo.HasDv | Should -BeFalse -Because 'hvc1 без DOVI config не является DV'
            $plainInfo.FallbackStatus | Should -Be 'not_applicable' -Because 'fallback для MP4 не запускается и без тега'
            $plainInfo.DetectionStatus | Should -Be 'not_found' -Because 'MP4 без DV-тега и config — подтверждённое отсутствие DV'
            $plainInfo.CheckIncomplete | Should -BeFalse -Because 'проверка MP4 без DV полная'
        }

        It 'Get-DvInfo уважает -NoDoviTool для MKV' {
            $video = [pscustomobject]@{
                codec_name       = 'hevc'
                codec_tag_string = '[0][0][0][0]'
                side_data_list   = @()
            }
            $info = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' -NoDoviTool $true
            $info.HasDv | Should -BeFalse -Because 'без side_data и fallback DV не найден'
            $info.FallbackStatus | Should -Be 'disabled' -Because 'fallback отключён флагом'
            $info.DetectionStatus | Should -Be 'disabled' -Because 'статус отключённой проверки'
            $info.CheckIncomplete | Should -BeTrue -Because 'отключённая проверка неполная'
            $info.Source | Should -Match 'отключён' -Because 'источник указывает на отключённый dovi_tool'
        }
    }

    Context 'Fallback через dovi_tool' {
        It 'Get-DvInfo различает dovi_tool_missing, parse_failed, no_rpu, error и timeout' {
            $video = [pscustomobject]@{
                codec_name       = 'hevc'
                codec_tag_string = '[0][0][0][0]'
                side_data_list   = @()
            }

            $missing = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
                -NoDoviTool $false -DoviToolPath ''
            $missing.HasDv | Should -BeFalse -Because 'без dovi_tool DV не подтверждён'
            $missing.FallbackStatus | Should -Be 'dovi_tool_missing' -Because 'fallback-статус отсутствующего dovi_tool'
            $missing.DetectionStatus | Should -Be 'tool_missing' -Because 'статус отсутствующего dovi_tool'
            $missing.CheckIncomplete | Should -BeTrue -Because 'проверка без dovi_tool неполная'
            $missing.Source | Should -Match 'не найден' -Because 'источник указывает на отсутствующий dovi_tool'

            $oldMode = $env:GR_TEST_DOVI_MODE
            $oldProfile = $env:GR_TEST_DOVI_RPU_PROFILE
            $oldArgsFile = $env:GR_TEST_MOCK_ARGS_FILE
            $argsFile = Join-Path $TestDrive ('dovi_mock_args_' + [guid]::NewGuid().ToString('N') + '.txt')
            try {
                $env:GR_TEST_MOCK_ARGS_FILE = $argsFile
                $env:GR_TEST_DOVI_MODE = 'parse_failed'
                $env:GR_TEST_DOVI_RPU_PROFILE = $null
                $parseFailed = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
                    -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 5
                $parseFailed.HasDv | Should -BeFalse -Because 'parse_failed не подтверждает DV'
                $parseFailed.FallbackStatus | Should -Be 'parse_failed' -Because 'fallback-статус parse_failed'
                $parseFailed.DetectionStatus | Should -Be 'error' -Because 'parse_failed — статус ошибки'
                $parseFailed.CheckIncomplete | Should -BeTrue -Because 'parse_failed — неполная проверка'

                $env:GR_TEST_DOVI_MODE = 'error'
                $toolError = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
                    -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 5
                $toolError.FallbackStatus | Should -Be 'error' -Because 'fallback-статус ошибки dovi_tool'
                $toolError.DetectionStatus | Should -Be 'error' -Because 'статус ошибки dovi_tool'
                $toolError.CheckIncomplete | Should -BeTrue -Because 'ошибка dovi_tool — неполная проверка'
                $toolError.ErrorText | Should -Match 'simulated extract error' -Because 'stderr dovi_tool сохраняется в результате'
                $toolError.Source | Should -Match 'simulated extract error' -Because 'stderr dovi_tool включается в сообщение об ошибке'

                $env:GR_TEST_DOVI_MODE = $null
                $noRpu = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
                    -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 5
                $noRpu.HasDv | Should -BeFalse -Because 'no_rpu не подтверждает DV'
                $noRpu.FallbackStatus | Should -Be 'no_rpu' -Because 'fallback-статус no_rpu'
                $noRpu.DetectionStatus | Should -Be 'not_found' -Because 'no_rpu — подтверждённое отсутствие DV'
                $noRpu.CheckIncomplete | Should -BeFalse -Because 'no_rpu — полная проверка'

                $env:GR_TEST_DOVI_MODE = 'timeout'
                $timedOut = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
                    -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 1
                $timedOut.HasDv | Should -BeFalse -Because 'timeout не подтверждает DV'
                $timedOut.FallbackStatus | Should -Be 'timeout' -Because 'fallback-статус timeout'
                $timedOut.DetectionStatus | Should -Be 'timeout' -Because 'статус timeout'
                $timedOut.CheckIncomplete | Should -BeTrue -Because 'timeout — неполная проверка'

                $env:GR_TEST_DOVI_MODE = 'rpu'
                $env:GR_TEST_DOVI_RPU_PROFILE = '8'
                $found = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
                    -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 5
                $found.HasDv | Should -BeTrue -Because 'RPU подтверждает DV'
                $found.Profile | Should -Be 8 -Because 'профиль из RPU'
                $found.HasConfigRecord | Should -BeFalse -Because 'DOVI config отсутствует при определении по RPU'
                $found.DetectionStatus | Should -Be 'found' -Because 'статус найденного по RPU DV'
                $found.CheckIncomplete | Should -BeFalse -Because 'проверка по RPU полная'
            } finally {
                $env:GR_TEST_DOVI_MODE = $oldMode
                $env:GR_TEST_DOVI_RPU_PROFILE = $oldProfile
                $env:GR_TEST_MOCK_ARGS_FILE = $oldArgsFile
            }
        }
    }

    Context 'Запуск внешних процессов' {
        It 'ConvertTo-ProcessArguments экранирует кавычки, слэши и пустые аргументы' {
            ConvertTo-ProcessArguments @('') | Should -Be '""' -Because 'пустой аргумент'
            ConvertTo-ProcessArguments @('plain') | Should -Be 'plain' -Because 'простой аргумент'
            ConvertTo-ProcessArguments @('with space') | Should -Be '"with space"' -Because 'аргумент с пробелом'
            ConvertTo-ProcessArguments @('He said "Hi"') | Should -Be '"He said \"Hi\""' -Because 'кавычки в аргументе'
            ConvertTo-ProcessArguments @('a\"b') | Should -Be '"a\\\"b"' -Because 'обратный слэш перед кавычкой'
            ConvertTo-ProcessArguments @('path with space\') | Should -Be '"path with space\\"' -Because 'завершающий обратный слэш'
            ConvertTo-ProcessArguments @('"') | Should -Be '"\""' -Because 'аргумент из одной кавычки'
            ConvertTo-ProcessArguments @('', 'with space', 'plain') | Should -Be '"" "with space" plain' -Because 'несколько аргументов'
        }

        It 'ConvertTo-ProcessArguments передаёт спецсимволы во внешний процесс без искажений' {
            $psExe = (Get-Process -Id $PID).Path
            $argScript = Join-Path $TestDrive ('dovi_args_' + [guid]::NewGuid().ToString('N') + '.ps1')
            $content = @(
                'param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Items)'
                '[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)'
                'foreach ($item in $Items) { [Console]::Out.WriteLine([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]$item))) }'
            ) -join "`r`n"
            [IO.File]::WriteAllText($argScript, $content, [Text.Encoding]::ASCII)

            $expectedArgs = @('He said "Hi"', 'a\"b', 'path with space\trailing\', 'quote"slash\')
            $captureArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $argScript) + $expectedArgs
            $res = Invoke-Capture -Exe $psExe -Arguments $captureArgs
            $res.ExitCode | Should -Be 0 -Because ('код возврата разбора аргументов: ' + $res.StandardError)
            $actualArgs = @(([string]$res.Output).Trim() -split "`r?`n" | Where-Object { $_ -ne '' } | ForEach-Object {
                [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($_))
            })
            $actualArgs.Count | Should -Be $expectedArgs.Count -Because 'количество переданных аргументов'
            for ($i = 0; $i -lt $expectedArgs.Count; $i++) {
                $actualArgs[$i] | Should -Be $expectedArgs[$i] -Because ("аргумент {0}" -f $i)
            }
        }

        It 'Invoke-Capture возвращает StandardError и код ошибки' {
            $psExe = (Get-Process -Id $PID).Path
            $res = Invoke-Capture -Exe $psExe -Arguments @(
                '-NoProfile', '-Command', "[Console]::Error.WriteLine('capture-stderr-line'); exit 3"
            )

            $res.ExitCode | Should -Be 3 -Because 'код возврата внешнего процесса'
            [string]$res.StandardError | Should -Match 'capture-stderr-line' -Because 'stderr возвращается в StandardError'
            $res.TimedOut | Should -BeFalse -Because 'обычная ошибка не должна быть таймаутом'
        }

        It 'Get-MediaProbe включает stderr ffprobe в сообщение об ошибке' {
            $oldRealFfprobe = $env:GR_TEST_REAL_FFPROBE
            try {
                $env:GR_TEST_REAL_FFPROBE = $null
                { Get-MediaProbe -File 'missing.mkv' -FfprobePath $script:FfprobeMock } |
                    Should -Throw -ExpectedMessage '*ffprobe не смог прочитать файл*GR_TEST_REAL_FFPROBE is not set*' -Because 'stderr ffprobe в ошибке'
            } finally {
                $env:GR_TEST_REAL_FFPROBE = $oldRealFfprobe
            }
        }

        It 'Invoke-Capture прерывает долгий процесс по таймауту' {
            $psExe = (Get-Process -Id $PID).Path
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $res = Invoke-Capture -Exe $psExe -Arguments @('-NoProfile', '-Command', 'Start-Sleep -Seconds 15') -TimeoutSeconds 1
            $sw.Stop()

            $res.TimedOut | Should -BeTrue -Because 'долгий процесс должен быть помечен таймаутом'
            $res.ExitCode | Should -Be -2 -Because 'код возврата при таймауте'
            $sw.Elapsed.TotalSeconds | Should -BeLessThan 8 -Because 'таймаут не должен ждать завершения процесса'
        }

        It 'Invoke-Capture при таймауте завершает дочерние процессы' {
            $psExe = (Get-Process -Id $PID).Path
            $pidFile = Join-Path $TestDrive ('dovi_child_' + [guid]::NewGuid().ToString('N') + '.pid')
            $parentScript = Join-Path $TestDrive ('dovi_parent_' + [guid]::NewGuid().ToString('N') + '.ps1')
            $parentContent = @(
                'param([string]$PidFile)'
                '$child = Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList @(''-NoProfile'', ''-Command'', ''Start-Sleep -Seconds 30'') -PassThru'
                'Set-Content -LiteralPath $PidFile -Value $child.Id'
                'Start-Sleep -Seconds 30'
            ) -join "`r`n"
            [IO.File]::WriteAllText($parentScript, $parentContent, [Text.Encoding]::ASCII) | Out-Null
            $childPid = 0
            try {
                $res = Invoke-Capture -Exe $psExe -Arguments @(
                    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $parentScript, $pidFile
                ) -TimeoutSeconds 4
                $res.TimedOut | Should -BeTrue -Because 'родительский процесс должен быть помечен таймаутом'
                Test-Path -LiteralPath $pidFile | Should -BeTrue -Because 'дочерний процесс должен успеть запуститься'
                $childPid = [int](Get-Content -LiteralPath $pidFile -Raw).Trim()

                $stopped = $false
                for ($i = 0; $i -lt 30; $i++) {
                    $child = Get-Process -Id $childPid -ErrorAction SilentlyContinue
                    if (-not $child) {
                        $stopped = $true
                        break
                    }
                    Start-Sleep -Milliseconds 100
                }
                $stopped | Should -BeTrue -Because 'дочерний процесс должен быть завершён вместе с деревом'
            } finally {
                if ($childPid -gt 0) {
                    $leftover = Get-Process -Id $childPid -ErrorAction SilentlyContinue
                    if ($leftover) {
                        try { Stop-Process -Id $childPid -Force } catch { $null = $_ }
                    }
                }
            }
        }
    }

    Context 'Вердикты совместимости LG' {
        It 'Get-LgVideoVerdict: MKV с DV требует remux в MP4' {
            $verdict = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MKV' -CodecTag '')
            $verdict | Should -Match 'MKV' -Because 'вердикт упоминает MKV'
            $verdict | Should -Match 'remux в MP4' -Because 'вердикт требует remux в MP4'
            $verdict | Should -Match 'Profile 8\.1' -Because 'вердикт содержит профиль'
        }

        It 'Get-LgVideoVerdict: корректный MP4 с DV-тегом и config — OK' {
            $verdictDvh1 = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag 'dvh1')
            $verdictDvh1 | Should -Match '^OK' -Because 'dvh1 + DOVI config должен быть OK'

            $verdictDvhe = Get-LgVideoVerdict (New-DvInfoForTest -DvProfile 5 -ProfileLabel '5' -ContainerKind 'MP4' -CodecTag 'dvhe')
            $verdictDvhe | Should -Match '^OK' -Because 'dvhe + DOVI config должен быть OK'
        }

        It 'Get-LgVideoVerdict: MP4 с hev1/hvc1 не подходит для LG' {
            foreach ($tag in @('hev1', 'hvc1')) {
                $verdict = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag $tag)
                $verdict | Should -Match ("тег '{0}' не подходит" -f $tag) -Because 'вердикт должен называть неподходящий тег'
                $verdict | Should -Match 'remux в MP4' -Because 'вердикт должен предлагать remux'
            }

            $verdict5 = Get-LgVideoVerdict (New-DvInfoForTest -DvProfile 5 -ProfileLabel '5' -ContainerKind 'MP4' -CodecTag 'hev1')
            $verdict5 | Should -Match 'Profile 5' -Because 'вердикт должен сохранять профиль'
        }

        It 'Get-LgVideoVerdict: MP4 без корректного DOVI config требует remux' {
            $noConfig = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag 'dvh1' -HasConfigRecord $false -ConfigValid $false)
            $noConfig | Should -Match 'нет DOVI configuration record' -Because 'отсутствие записи конфигурации'
            $noConfig | Should -Match 'remux в MP4' -Because 'предлагается remux'

            $badConfig = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag 'dvh1' -HasConfigRecord $true -ConfigValid $false)
            $badConfig | Should -Match 'некорректный DOVI configuration record' -Because 'некорректная запись конфигурации'

            $both = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag 'hev1' -HasConfigRecord $false -ConfigValid $false)
            $both | Should -Match 'нет DOVI configuration record' -Because 'указывается отсутствие config'
            $both | Should -Match "тег 'hev1' не подходит" -Because 'указывается неподходящий тег'
        }

        It 'Get-LgVideoVerdict: тег DV без config и профиля даёт понятный вердикт' {
            $info = [pscustomobject]@{
                HasDv           = $true
                Profile         = $null
                ProfileLabel    = $null
                HasConfigRecord = $false
                ConfigValid     = $false
                CodecTag        = 'dvh1'
                ContainerKind   = 'MP4'
                Source          = 'test'
                CheckIncomplete = $false
            }
            $verdict = Get-LgVideoVerdict $info
            $verdict | Should -Match 'DOVI configuration record' -Because 'вердикт указывает отсутствие config'
            $verdict | Should -Match 'профиль' -Because 'вердикт указывает отсутствие профиля'
        }

        It 'Get-LgVideoVerdict: Profile 7 требует конвертацию и remux' {
            $verdict = Get-LgVideoVerdict (New-DvInfoForTest -DvProfile 7 -ProfileLabel '7' -ContainerKind 'MKV' -CodecTag '')
            $verdict | Should -Match '7 → 8\.1' -Because 'конвертация Profile 7'
            $verdict | Should -Match 'remux в MP4' -Because 'remux в MP4'
        }

        It 'Get-LgVideoVerdict: профили вне 5/7/8 явно не поддерживаются LG' {
            foreach ($unsupportedProfile in @(4, 6, 9)) {
                $verdict = Get-LgVideoVerdict (New-DvInfoForTest -DvProfile $unsupportedProfile -ProfileLabel ([string]$unsupportedProfile) -ContainerKind 'MP4' -CodecTag 'dvh1')
                $verdict | Should -Match ("Profile {0} не поддерживается LG" -f $unsupportedProfile) -Because 'вердикт называет неподдерживаемый профиль'
                $verdict | Should -Match 'Profile 5 и 8\.x' -Because 'вердикт перечисляет поддерживаемые профили'
                $verdict | Should -Match 'рекомендуется' -Because 'вердикт содержит рекомендацию'
                $verdict | Should -Not -Match '^OK' -Because 'неподдерживаемый профиль не должен получать OK'
            }
        }

        It 'Get-LgVideoVerdict: без DV и неполная проверка fallback' {
            $noDv = Get-LgVideoVerdict (New-DvInfoForTest -HasDv $false -DvProfile $null)
            $noDv | Should -Match 'без Dolby Vision' -Because 'вердикт для файла без DV'

            $timeout = Get-LgVideoVerdict (New-DvInfoForTest -HasDv $false -DvProfile $null -CheckIncomplete $true)
            $timeout | Should -Match 'таймаут' -Because 'вердикт должен отличать таймаут проверки'
            $timeout | Should -Match 'не подтверждён' -Because 'DV не подтверждён при таймауте'

            $variants = @(
                @{ Status = 'disabled'; Pattern = 'отключена' }
                @{ Status = 'tool_missing'; Pattern = 'dovi_tool не найден' }
                @{ Status = 'error'; Pattern = 'ошибка проверки' }
                @{ Status = 'unknown'; Pattern = 'не проверен' }
            )
            foreach ($variant in $variants) {
                $verdict = Get-LgVideoVerdict (New-DvInfoForTest -HasDv $false -DvProfile $null -CheckIncomplete $true -DetectionStatus $variant.Status)
                $verdict | Should -Match $variant.Pattern -Because ("вердикт для статуса {0}" -f $variant.Status)
                $verdict | Should -Not -Match 'без Dolby Vision' -Because ("неполная проверка ({0}) не должна давать вердикт «без Dolby Vision»" -f $variant.Status)
            }
        }
    }
}
