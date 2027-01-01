# Pester-тесты вспомогательных функций Convert-DolbyVisionMp4.ps1.

Describe 'Convert-DolbyVisionMp4 helpers' -Tag Unit {
    BeforeAll {
        $scriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts\Convert-DolbyVisionMp4.ps1'
        . $scriptPath -Path 'unused'
    }

    Context 'Версии и preflight' {
        It 'Get-ScriptVersion возвращает версию SemVer' {
            (Get-ScriptVersion) | Should -Match '^\d+\.\d+\.\d+$' -Because 'версия скрипта должна соответствовать SemVer'
        }

        It 'Parse-ToolVersion разбирает версии ffmpeg, ffprobe и dovi_tool' {
            $ffmpeg = Parse-ToolVersion ("ffmpeg version 9.1-full_build-www.gyan.dev Copyright (c) 2000-2026`nbuilt with gcc")
            $ffmpeg | Should -Not -BeNullOrEmpty -Because 'версия ffmpeg должна разбираться'
            $ffmpeg.Text | Should -Be '9.1' -Because 'текст версии ffmpeg'
            $ffmpeg.Major | Should -Be 9 -Because 'мажорная версия ffmpeg'
            $ffmpeg.Minor | Should -Be 1 -Because 'минорная версия ffmpeg'

            $dovi = Parse-ToolVersion 'dovi_tool 2.3.5'
            $dovi | Should -Not -BeNullOrEmpty -Because 'версия dovi_tool должна разбираться'
            $dovi.Text | Should -Be '2.3.5' -Because 'текст версии dovi_tool'
            $dovi.Patch | Should -Be 5 -Because 'патч-версия dovi_tool'

            Parse-ToolVersion '' | Should -BeNullOrEmpty -Because 'пустой вывод не должен разбираться'
            Parse-ToolVersion 'unknown build' | Should -BeNullOrEmpty -Because 'вывод без версии не должен разбираться'
        }

        It 'Test-ListContainsName находит BSF и энкодеры в списках FFmpeg' {
            $bsfs = "dovi_rpu`nhevc_metadata"
            Test-ListContainsName -Output $bsfs -Name 'dovi_rpu' | Should -BeTrue -Because 'dovi_rpu должен находиться'
            Test-ListContainsName -Output $bsfs -Name 'hevc_metadata' | Should -BeTrue -Because 'hevc_metadata должен находиться'
            Test-ListContainsName -Output $bsfs -Name 'dovi' | Should -BeFalse -Because 'частичное совпадение не считается'

            $encoders = " A....D aac                  AAC (Advanced Audio Coding)`n A....D ac3                  ATSC A/52A (AC-3)`n A....D eac3                 ATSC A/52 E-AC-3"
            Test-ListContainsName -Output $encoders -Name 'eac3' | Should -BeTrue -Because 'eac3 должен находиться'
            Test-ListContainsName -Output $encoders -Name 'ac3' | Should -BeTrue -Because 'ac3 должен находиться'
            Test-ListContainsName -Output $encoders -Name 'aac' | Should -BeTrue -Because 'aac должен находиться'
            Test-ListContainsName -Output $encoders -Name 'ac3_mf' | Should -BeFalse -Because 'отсутствующий энкодер не должен находиться'
        }

        It 'Get-PreflightResult отмечает отсутствие обязательных компонентов' {
            $result = Get-PreflightResult -FfmpegPath '' -FfprobePath '' -DoviToolPath ''
            $result.Ok | Should -BeFalse -Because 'при отсутствии ffmpeg preflight не должен проходить'
            $result.Status | Should -Be 'FAIL' -Because 'итоговый статус при ошибках'
            $result.Failures.Count | Should -Be 6 -Because 'количество ошибок обязательных компонентов'
            $result.Warnings.Count | Should -Be 1 -Because 'dovi_tool должен давать предупреждение, а не ошибку'
            $result.Warnings[0].Name | Should -Be 'dovi_tool' -Because 'предупреждение относится к dovi_tool'
            $result.Checks.Count | Should -Be 7 -Because 'общее количество строк проверки'

            $checkNames = @($result.Checks | ForEach-Object { $_.Name })
            $checkNames | Should -Not -Contain 'BSF dovi_split' -Because 'dovi_split не должен проверяться preflight'

            foreach ($name in @('BSF dovi_rpu', 'Энкодер eac3', 'Энкодер ac3', 'Энкодер aac')) {
                $check = @($result.Checks | Where-Object { $_.Name -eq $name })[0]
                $check.Status | Should -Be 'FAIL' -Because ("{0} должен быть FAIL при отсутствии ffmpeg" -f $name)
                $check.Details | Should -Match 'не проверено' -Because ("{0} должен быть помечен как не проверенный" -f $name)
            }
        }

        It 'Get-PreflightResult не запускает BSF и энкодеры при устаревшем ffmpeg' {
            Mock Invoke-Capture {
                param([string]$Exe, [string[]]$Arguments)

                if ($Exe -like '*ffmpeg*' -and $Arguments -contains '-version') {
                    return [pscustomobject]@{ ExitCode = 0; Output = 'ffmpeg version 8.0 Copyright (c)'; StandardError = '' }
                }
                if ($Exe -like '*ffprobe*' -and $Arguments -contains '-version') {
                    return [pscustomobject]@{ ExitCode = 0; Output = 'ffprobe version 9.1 Copyright (c)'; StandardError = '' }
                }
                throw ("Неожиданный вызов внешнего инструмента: {0} {1}" -f $Exe, ($Arguments -join ' '))
            }

            $result = Get-PreflightResult -FfmpegPath 'ffmpeg.exe' -FfprobePath 'ffprobe.exe' -DoviToolPath ''

            $result.Status | Should -Be 'FAIL' -Because 'устаревший ffmpeg должен давать FAIL'
            $result.Failures.Count | Should -Be 5 -Because 'ошибки ffmpeg, BSF и трёх энкодеров'
            foreach ($name in @('BSF dovi_rpu', 'Энкодер eac3', 'Энкодер ac3', 'Энкодер aac')) {
                $check = @($result.Checks | Where-Object { $_.Name -eq $name })[0]
                $check.Status | Should -Be 'FAIL' -Because ("{0} должен быть FAIL при устаревшем ffmpeg" -f $name)
                $check.Details | Should -Match 'не проверено: версия ffmpeg ниже требуемой' -Because ("{0} должен явно указывать, что проверка не выполнялась" -f $name)
            }
        }

        It 'Get-PreflightResult обходится без dovi_split в сборке FFmpeg' {
            Mock Invoke-Capture {
                param([string]$Exe, [string[]]$Arguments)

                if ($Exe -like '*ffmpeg*' -and $Arguments -contains '-version') {
                    return [pscustomobject]@{ ExitCode = 0; Output = 'ffmpeg version 9.1 Copyright (c)'; StandardError = '' }
                }
                if ($Exe -like '*ffmpeg*' -and $Arguments -contains '-bsfs') {
                    return [pscustomobject]@{ ExitCode = 0; Output = "dovi_rpu`nhevc_metadata"; StandardError = '' }
                }
                if ($Exe -like '*ffmpeg*' -and $Arguments -contains '-encoders') {
                    return [pscustomobject]@{
                        ExitCode = 0
                        Output = " A....D aac  AAC`n A....D ac3  AC-3`n A....D eac3 E-AC-3"
                        StandardError = ''
                    }
                }
                if ($Exe -like '*ffprobe*' -and $Arguments -contains '-version') {
                    return [pscustomobject]@{ ExitCode = 0; Output = 'ffprobe version 9.1 Copyright (c)'; StandardError = '' }
                }
                if ($Exe -like '*dovi_tool*' -and $Arguments -contains '--version') {
                    return [pscustomobject]@{ ExitCode = 0; Output = 'dovi_tool 2.3.5'; StandardError = '' }
                }
                throw ("Неожиданный вызов внешнего инструмента: {0} {1}" -f $Exe, ($Arguments -join ' '))
            }

            $result = Get-PreflightResult -FfmpegPath 'ffmpeg.exe' -FfprobePath 'ffprobe.exe' -DoviToolPath 'dovi_tool.exe'

            $result.Ok | Should -BeTrue -Because 'preflight должен проходить без dovi_split'
            $result.Status | Should -Be 'OK' -Because 'все обязательные компоненты доступны'
            $checkNames = @($result.Checks | ForEach-Object { $_.Name })
            $checkNames | Should -Not -Contain 'BSF dovi_split' -Because 'dovi_split не должен требоваться'
            @($result.Checks | Where-Object { $_.Name -eq 'BSF dovi_rpu' })[0].Status | Should -Be 'OK' -Because 'dovi_rpu доступен'
        }

        It 'Get-DvProfileSupport классифицирует профили Dolby Vision для LG' {
            (Get-DvProfileSupport -DvProfile 5).Status | Should -Be 'supported' -Because 'Profile 5 поддерживается напрямую'
            (Get-DvProfileSupport -DvProfile 8).Status | Should -Be 'supported' -Because 'Profile 8.x поддерживается напрямую'
            (Get-DvProfileSupport -DvProfile 7).Status | Should -Be 'convert' -Because 'Profile 7 требует преобразования'
            (Get-DvProfileSupport -DvProfile 4).Status | Should -Be 'unsupported' -Because 'Profile 4 не поддерживается'
            (Get-DvProfileSupport -DvProfile 6).Status | Should -Be 'unsupported' -Because 'Profile 6 не поддерживается'
            (Get-DvProfileSupport -DvProfile 9).Status | Should -Be 'unsupported' -Because 'Profile 9 не поддерживается'
            (Get-DvProfileSupport -DvProfile $null).Status | Should -Be 'unknown' -Because 'неопределённый профиль'
            (Get-LgSupportedDvProfilesText) | Should -Match 'Profile 5 и 8\.x' -Because 'текст поддерживаемых профилей'
        }
    }

    Context 'Проверки Dolby Vision, режимов и аудио' {
        It 'Assert-LgDvProfileSupported отклоняет неподдерживаемые и неизвестные профили DV' {
            $supported5 = [pscustomobject]@{ HasDv = $true; Profile = 5; ProfileLabel = '5' }
            $supported8 = [pscustomobject]@{ HasDv = $true; Profile = 8; ProfileLabel = '8.1' }
            $convert7 = [pscustomobject]@{ HasDv = $true; Profile = 7; ProfileLabel = '7' }
            $noDv = [pscustomobject]@{ HasDv = $false; Profile = $null; ProfileLabel = $null }
            $unsupported = [pscustomobject]@{ HasDv = $true; Profile = 4; ProfileLabel = '4' }
            $unknown = [pscustomobject]@{ HasDv = $true; Profile = $null; ProfileLabel = $null }

            { Assert-LgDvProfileSupported -DvInfo $supported5 } | Should -Not -Throw
            { Assert-LgDvProfileSupported -DvInfo $supported8 } | Should -Not -Throw
            { Assert-LgDvProfileSupported -DvInfo $convert7 } | Should -Not -Throw
            { Assert-LgDvProfileSupported -DvInfo $convert7 -Mode 'Auto' } | Should -Not -Throw
            { Assert-LgDvProfileSupported -DvInfo $convert7 -Mode 'P7ToP81' } | Should -Not -Throw
            { Assert-LgDvProfileSupported -DvInfo $noDv } | Should -Not -Throw

            { Assert-LgDvProfileSupported -DvInfo $convert7 -Mode 'Remux' } |
                Should -Throw -ExpectedMessage '*Remux*Profile 7*Auto*P7ToP81*' -Because 'Profile 7 в режиме Remux'
            { Assert-LgDvProfileSupported -DvInfo $unsupported } |
                Should -Throw -ExpectedMessage '*Profile 4 не поддерживается LG*Profile 5 и 8.x*Рекомендация*' -Because 'неподдерживаемый профиль'
            { Assert-LgDvProfileSupported -DvInfo $unknown } |
                Should -Throw -ExpectedMessage '*профиль не определён*Profile 5 и 8.x*Рекомендация*' -Because 'неопределённый профиль'
        }

        It 'Get-DvProfileText и Assert-ModeRequirements проверяют режим, профиль и dovi_tool' {
            $p5 = [pscustomobject]@{ HasDv = $true; Profile = 5; ProfileLabel = '5' }
            $p7 = [pscustomobject]@{ HasDv = $true; Profile = 7; ProfileLabel = '7' }
            $noDv = [pscustomobject]@{ HasDv = $false; Profile = $null; ProfileLabel = $null }
            $incomplete = [pscustomobject]@{ HasDv = $false; Profile = $null; ProfileLabel = $null }

            Get-DvProfileText -DvInfo $p7 | Should -Be 'Profile 7' -Because 'текст профиля 7'
            Get-DvProfileText -DvInfo $incomplete -CheckIncomplete $true -DetectionStatus 'tool_missing' |
                Should -Be 'не проверено (tool_missing)' -Because 'текст неполной проверки'
            Get-DvProfileText -DvInfo $noDv | Should -Be 'нет' -Because 'текст отсутствия DV'

            Assert-ModeRequirements -DvInfo $p7 -Mode 'P7ToP81' -DoviToolPath 'C:\dovi_tool.exe' |
                Should -BeTrue -Because 'P7ToP81 для Profile 7 с dovi_tool'
            Assert-ModeRequirements -DvInfo $p7 -Mode 'Auto' -DoviToolPath 'C:\dovi_tool.exe' |
                Should -BeTrue -Because 'Auto для Profile 7 с dovi_tool'
            Assert-ModeRequirements -DvInfo $p5 -Mode 'Auto' -DoviToolPath '' |
                Should -BeFalse -Because 'Auto для Profile 5 без dovi_tool'
            Assert-ModeRequirements -DvInfo $noDv -Mode 'Auto' -DoviToolPath '' |
                Should -BeFalse -Because 'Auto без DV'

            { Assert-ModeRequirements -DvInfo $p5 -Mode 'P7ToP81' -DoviToolPath 'C:\dovi_tool.exe' } |
                Should -Throw -ExpectedMessage '*P7ToP81*Profile 7*Profile 5*' -Because 'P7ToP81 с Profile 5'
            { Assert-ModeRequirements -DvInfo $noDv -Mode 'P7ToP81' -DoviToolPath 'C:\dovi_tool.exe' } |
                Should -Throw -ExpectedMessage '*P7ToP81*Profile 7*нет*' -Because 'P7ToP81 без DV'
            { Assert-ModeRequirements -DvInfo $p7 -Mode 'P7ToP81' -DoviToolPath '' } |
                Should -Throw -ExpectedMessage '*Profile 7*dovi_tool*' -Because 'P7ToP81 без dovi_tool'
            { Assert-ModeRequirements -DvInfo $p7 -Mode 'Auto' -DoviToolPath '' } |
                Should -Throw -ExpectedMessage '*Profile 7*dovi_tool*' -Because 'Auto с Profile 7 без dovi_tool'
        }

        It 'Assert-AudioSettings отклоняет битрейт выше допустимого для AC3' {
            { Assert-AudioSettings -Audio 'Ac3' -AudioBitrate 640 } | Should -Not -Throw
            { Assert-AudioSettings -Audio 'Auto' -AudioBitrate 1536 } | Should -Not -Throw
            { Assert-AudioSettings -Audio 'Eac3' -AudioBitrate 1536 } | Should -Not -Throw
            { Assert-AudioSettings -Audio 'Ac3' -AudioBitrate 768 } |
                Should -Throw -ExpectedMessage '*768*AC3*640*' -Because 'AC3 выше 640 кбит/с'
        }
    }

    Context 'Форматирование, диск, временные каталоги и логи' {
        It 'Format-ByteSize форматирует GiB' {
            Format-ByteSize ([int64](1.5GB)) | Should -Be '1.50 GiB' -Because 'размер в GiB'
        }

        It 'Parse-FrameRate разбирает рациональные значения' {
            $fps = Parse-FrameRate '24000/1001'
            [Math]::Abs($fps - 23.976023976) | Should -BeLessThan 0.0001 -Because ("неожиданный fps: {0}" -f $fps)
            Parse-FrameRate '0/0' | Should -Be 0 -Because 'нулевой знаменатель'
            Parse-FrameRate '' | Should -Be 0 -Because 'пустая строка'
            Parse-FrameRate 'abc' | Should -Be 0 -Because 'некорректное значение'
        }

        It 'Test-VfrVideo отличает CFR от VFR' {
            $cfr = [pscustomobject]@{ avg_frame_rate = '24000/1001'; r_frame_rate = '24000/1001' }
            $vfr = [pscustomobject]@{ avg_frame_rate = '30000/1001'; r_frame_rate = '60000/1001' }
            $unknown = [pscustomobject]@{ avg_frame_rate = '0/0'; r_frame_rate = '0/0' }

            Test-VfrVideo -Video $cfr | Should -BeFalse -Because 'CFR не должен считаться VFR'
            Test-VfrVideo -Video $vfr | Should -BeTrue -Because 'VFR должен определяться'
            Test-VfrVideo -Video $unknown | Should -BeFalse -Because 'неизвестный fps не должен считаться VFR'
        }

        It 'Get-FreeSpaceBytes и Assert-FreeSpace проверяют место на диске' {
            $probeDir = Join-Path $TestDrive 'space_probe'
            New-Item -ItemType Directory -Path $probeDir -Force | Out-Null

            $free = Get-FreeSpaceBytes -Path $probeDir
            $free | Should -Not -BeNullOrEmpty -Because 'свободное место должно определяться'
            $free | Should -BeGreaterThan 0 -Because 'свободное место должно быть положительным'

            { Assert-FreeSpace -Path $probeDir -RequiredBytes 1 } | Should -Not -Throw
            { Assert-FreeSpace -Path $probeDir -RequiredBytes ([int64]::MaxValue) } |
                Should -Throw -ExpectedMessage '*Недостаточно свободного места*требуется*доступно*' -Because 'нехватка места'
        }

        It 'Remove-OrphanedTempDirs удаляет только осиротевшие .dovi_tmp_*' {
            $root = Join-Path $TestDrive 'cleanup_orphaned'
            $oldDir = Join-Path $root '.dovi_tmp_old'
            $newDir = Join-Path $root '.dovi_tmp_new'
            $keepDir = Join-Path $root '.keep'
            $tempFile = Join-Path $root '.dovi_tmp_file'

            New-Item -ItemType Directory -Path $oldDir, $newDir, $keepDir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $oldDir 'source.hevc') -Value 'old'
            Set-Content -LiteralPath (Join-Path $newDir 'source.hevc') -Value 'new'
            Set-Content -LiteralPath $tempFile -Value 'file'
            (Get-Item -LiteralPath $oldDir).LastWriteTime = (Get-Date).AddDays(-2)
            (Get-Item -LiteralPath $newDir).LastWriteTime = Get-Date

            $removed = Remove-OrphanedTempDirs -Roots @($root)
            $removed | Should -Be 1 -Because 'количество удалённых старых каталогов'
            Test-Path -LiteralPath $oldDir | Should -BeFalse -Because 'старый каталог должен быть удалён'
            Test-Path -LiteralPath $newDir | Should -BeTrue -Because 'свежий каталог без -Force не удаляется'
            Test-Path -LiteralPath $keepDir | Should -BeTrue -Because 'посторонний каталог не удаляется'
            Test-Path -LiteralPath $tempFile | Should -BeTrue -Because 'файл с похожим именем не удаляется'

            $removedForce = Remove-OrphanedTempDirs -Roots @($root) -Force
            $removedForce | Should -Be 1 -Because 'количество удалённых каталогов с -Force'
            Test-Path -LiteralPath $newDir | Should -BeFalse -Because 'свежий каталог должен удаляться с -Force'
            Test-Path -LiteralPath $keepDir | Should -BeTrue -Because 'посторонний каталог не удаляется с -Force'
        }

        It 'Remove-OrphanedTempDirs рекурсивно находит вложенные .dovi_tmp_*' {
            $root = Join-Path $TestDrive 'cleanup_nested'
            $oldDir = Join-Path $root 'one\two\.dovi_tmp_nested_old'
            $newDir = Join-Path $root 'one\three\.dovi_tmp_nested_new'
            $keepDir = Join-Path $root 'one\two\.keep'

            New-Item -ItemType Directory -Path $oldDir, $newDir, $keepDir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $oldDir 'source.hevc') -Value 'old'
            Set-Content -LiteralPath (Join-Path $newDir 'source.hevc') -Value 'new'
            (Get-Item -LiteralPath $oldDir).LastWriteTime = (Get-Date).AddDays(-2)
            (Get-Item -LiteralPath $newDir).LastWriteTime = Get-Date

            $removed = Remove-OrphanedTempDirs -Roots @($root)
            $removed | Should -Be 1 -Because 'количество удалённых вложенных старых каталогов'
            Test-Path -LiteralPath $oldDir | Should -BeFalse -Because 'вложенный старый каталог должен быть удалён'
            Test-Path -LiteralPath $newDir | Should -BeTrue -Because 'вложенный свежий каталог без -Force не удаляется'
            Test-Path -LiteralPath $keepDir | Should -BeTrue -Because 'посторонний вложенный каталог не удаляется'

            $removedForce = Remove-OrphanedTempDirs -Roots @($root) -Force
            $removedForce | Should -Be 1 -Because 'количество удалённых вложенных каталогов с -Force'
            Test-Path -LiteralPath $newDir | Should -BeFalse -Because 'вложенный свежий каталог должен удаляться с -Force'
        }

        It 'Remove-OrphanedTempDirs не обходит и не удаляет reparse points' {
            $base = Join-Path $TestDrive 'cleanup_reparse'
            $root = Join-Path $base 'root'
            $target = Join-Path $base 'target'
            $victim = Join-Path $target '.dovi_tmp_victim'
            $junction = Join-Path $root 'link'
            $junctionTemp = Join-Path $root '.dovi_tmp_link'

            New-Item -ItemType Directory -Path $root, $victim -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $victim 'source.hevc') -Value 'victim'
            (Get-Item -LiteralPath $victim).LastWriteTime = (Get-Date).AddDays(-2)

            try {
                $null = & cmd.exe /c ('mklink /J "{0}" "{1}"' -f $junction, $target)
                $LASTEXITCODE | Should -Be 0 -Because 'не удалось создать junction для проверки'
                $null = & cmd.exe /c ('mklink /J "{0}" "{1}"' -f $junctionTemp, $target)
                $LASTEXITCODE | Should -Be 0 -Because 'не удалось создать junction .dovi_tmp_link для проверки'

                $removed = Remove-OrphanedTempDirs -Roots @($root) -Force
                $removed | Should -Be 0 -Because 'reparse point не должен считаться осиротевшим каталогом'
                Test-Path -LiteralPath $victim | Should -BeTrue -Because 'содержимое цели junction не должно удаляться'
                Test-Path -LiteralPath $junction | Should -BeTrue -Because 'junction не должен удаляться'
                Test-Path -LiteralPath $junctionTemp | Should -BeTrue -Because 'junction с именем .dovi_tmp_* не должен удаляться'
            } finally {
                if (Test-Path -LiteralPath $junction) { $null = & cmd.exe /c ('rmdir "{0}"' -f $junction) }
                if (Test-Path -LiteralPath $junctionTemp) { $null = & cmd.exe /c ('rmdir "{0}"' -f $junctionTemp) }
            }
        }

        It 'Remove-OrphanedTempDirs защищает активные временные каталоги по маркеру' {
            $root = Join-Path $TestDrive 'cleanup_active'
            $activeDir = Join-Path $root '.dovi_tmp_active'
            $reusedPidDir = Join-Path $root '.dovi_tmp_reused_pid'

            New-Item -ItemType Directory -Path $activeDir, $reusedPidDir -Force | Out-Null
            Set-TempDirMarker -Path $activeDir
            Set-Content -LiteralPath (Join-Path $activeDir 'source.hevc') -Value 'active'
            (Get-Item -LiteralPath $activeDir).LastWriteTime = (Get-Date).AddDays(-2)
            Set-Content -LiteralPath (Join-Path $reusedPidDir '.dovi_active') -Value ("{0} {1}" -f $PID, 1)
            (Get-Item -LiteralPath $reusedPidDir).LastWriteTime = (Get-Date).AddDays(-2)

            $removed = Remove-OrphanedTempDirs -Roots @($root) -Force
            $removed | Should -Be 1 -Because 'должен удаляться только каталог с чужим PID'
            Test-Path -LiteralPath $activeDir | Should -BeTrue -Because 'активный временный каталог не должен удаляться'
            Test-Path -LiteralPath $reusedPidDir | Should -BeFalse -Because 'каталог с переиспользованным PID должен удаляться'
        }

        It 'Get-LaunchParametersText форматирует параметры для лога' {
            $lines = @(Get-LaunchParametersText -BoundParameters ([ordered]@{
                Path   = @('a.mkv', 'b.mkv')
                Mode   = 'Auto'
                Force  = $true
                OutDir = ''
            }))
            $text = $lines -join "`n"
            $text | Should -Match '-Path: a\.mkv, b\.mkv' -Because 'массив путей должен перечисляться через запятую'
            $text | Should -Match '-Mode: Auto' -Because 'строковый параметр'
            $text | Should -Match '-Force: вкл\.' -Because 'включённый switch'
            $text | Should -Match '-OutDir: \(пусто\)' -Because 'пустое значение'

            $emptyLines = @(Get-LaunchParametersText -BoundParameters @{})
            $emptyLines.Count | Should -Be 1 -Because 'строка для пустого набора параметров'
            $emptyLines[0] | Should -Match 'нет параметров' -Because 'пустой набор параметров'
        }

        It 'Initialize-ConverterLog и Write-LogLine создают лог с временными метками' {
            $oldLogFile = $script:LogFilePath
            $logRoot = Join-Path $TestDrive 'log_test'
            New-Item -ItemType Directory -Path $logRoot -Force | Out-Null
            try {
                { Initialize-ConverterLog -LogPath (Join-Path $logRoot 'one.log') -LogDir $logRoot } |
                    Should -Throw -ExpectedMessage '*одновременно*LogPath*LogDir*' -Because 'взаимоисключающие параметры лога'

                $logFile = Initialize-ConverterLog -LogDir $logRoot
                $logFile | Should -Not -BeNullOrEmpty -Because 'лог в -LogDir должен создаваться'
                Test-Path -LiteralPath $logFile | Should -BeTrue -Because 'лог в -LogDir должен существовать'
                $logFile | Should -Match 'Convert-DolbyVisionMp4_\d{8}_\d{6}_\d+\.log$' -Because 'имя автоматического лога'

                Write-LogLine 'первая строка'
                Write-LogLine "строка один`nстрока два"
                $text = Get-Content -LiteralPath $logFile -Raw
                $text | Should -Match '\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] первая строка' -Because 'строка лога с отметкой времени'
                $text | Should -Match 'строка один\r?\n\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] строка два' -Because 'многострочная запись лога'

                $explicitLog = Join-Path $logRoot 'explicit.log'
                Initialize-ConverterLog -LogPath $explicitLog | Should -Be $explicitLog -Because 'явный путь лога'
                Write-LogLine 'явная запись'
                (Get-Content -LiteralPath $explicitLog -Raw) | Should -Match 'явная запись' -Because 'запись в явный лог'
            } finally {
                $script:LogFilePath = $oldLogFile
            }
        }

        It 'Get-ToolVersionLines выводит версии и статусы из preflight' {
            $preflight = [pscustomobject]@{
                Checks = @(
                    [pscustomobject]@{ Name = 'ffmpeg'; Details = '9.1 (C:\ffmpeg.exe)'; Status = 'OK' }
                    [pscustomobject]@{ Name = 'dovi_tool'; Details = 'не найден (нужен только для Profile 7)'; Status = 'WARN' }
                )
            }
            $text = (@(Get-ToolVersionLines -Preflight $preflight)) -join "`n"
            $text | Should -Match 'ffmpeg: 9\.1 .*\[OK\]' -Because 'строка ffmpeg'
            $text | Should -Match 'dovi_tool: .*\[WARN\]' -Because 'строка dovi_tool'
            $text | Should -Match 'ffprobe: не проверено' -Because 'отсутствующая проверка ffprobe'
        }
    }

    Context 'Аргументы, вывод и логирование' {
        It 'Format-CommandLine использует общее экранирование аргументов' {
            $line = Format-CommandLine 'C:\ffmpeg.exe' @('title=He said "Hi"', 'path with space\')
            $line | Should -Be '"C:\ffmpeg.exe" "title=He said \"Hi\"" "path with space\\"' -Because 'команда с кавычками и завершающим слэшем'
        }

        It 'Invoke-Native добавляет последние строки stderr в исключение при -Quiet без лога' {
            $psExe = (Get-Process -Id $PID).Path
            $oldUiLevel = $script:UiLevel
            $oldLogFile = $script:LogFilePath
            try {
                $script:UiLevel = 0
                $script:LogFilePath = $null
                $message = ''
                try {
                    Invoke-Native -Exe $psExe -Arguments @(
                        '-NoProfile', '-Command',
                        "[Console]::Error.WriteLine('native-stderr-tail'); [Console]::Error.WriteLine('last-error-line'); exit 7"
                    )
                } catch {
                    $message = $_.Exception.Message
                }

                $message | Should -Match 'кодом 7' -Because 'сообщение содержит код возврата'
                $message | Should -Match 'native-stderr-tail' -Because 'сообщение содержит stderr при -Quiet'
                $message | Should -Match 'last-error-line' -Because 'сообщение содержит последние строки stderr'
            } finally {
                $script:UiLevel = $oldUiLevel
                $script:LogFilePath = $oldLogFile
            }
        }

        It 'Get-ConversionOutputPath сохраняет папку-источник в OutDir' {
            $root = Join-Path $TestDrive 'paths'
            $movieDir = Join-Path $root 'Movies'
            $nestedDir = Join-Path $movieDir 'Nested'
            New-Item -ItemType Directory -Path $nestedDir -Force | Out-Null
            $explicitFile = Join-Path $movieDir 'movie.mkv'
            $nestedFile = Join-Path $nestedDir 'movie.mkv'
            Set-Content -LiteralPath $explicitFile -Value 'a'
            Set-Content -LiteralPath $nestedFile -Value 'b'
            $outDir = Join-Path $root 'Out'

            $explicitOut = Get-ConversionOutputPath -File (Get-Item -LiteralPath $explicitFile) -InputRoot $null -OutDir $outDir
            $explicitOut | Should -Be (Join-Path (Join-Path $outDir 'Movies') 'movie_dv.mp4') -Because 'путь для явного файла'

            $folderOut = Get-ConversionOutputPath -File (Get-Item -LiteralPath $nestedFile) -InputRoot $movieDir -OutDir $outDir
            $folderOut | Should -Be (Join-Path (Join-Path (Join-Path $outDir 'Movies') 'Nested') 'movie_dv.mp4') -Because 'путь для файла из папки'

            $sameDirOut = Get-ConversionOutputPath -File (Get-Item -LiteralPath $explicitFile) -InputRoot $null -OutDir ''
            $sameDirOut | Should -Be (Join-Path $movieDir 'movie_dv.mp4') -Because 'путь рядом с исходником'
        }

        It 'Get-OutputPathCollisionErrors находит коллизии итоговых путей' {
            $fileA = [pscustomobject]@{ FullName = 'C:\in\a\movie.mkv' }
            $fileB = [pscustomobject]@{ FullName = 'C:\in\b\movie.mkv' }
            $fileC = [pscustomobject]@{ FullName = 'C:\in\c\other.mkv' }
            $entries = @(
                [pscustomobject]@{ File = $fileA; OutputPath = 'C:\out\same\movie_dv.mp4' }
                [pscustomobject]@{ File = $fileB; OutputPath = 'c:\OUT\SAME\movie_dv.mp4' }
                [pscustomobject]@{ File = $fileC; OutputPath = 'C:\out\other\other_dv.mp4' }
            )

            $collisions = @(Get-OutputPathCollisionErrors -Entries $entries)
            $collisions.Count | Should -Be 1 -Because 'количество коллизий'
            $collisions[0].Files.Count | Should -Be 2 -Because 'число конфликтующих файлов'
            $collisions[0].Message | Should -Match 'Конфликт итоговых путей.*movie_dv\.mp4.*movie\.mkv' -Because 'понятное сообщение о коллизии'

            $single = @(
                [pscustomobject]@{ File = $fileA; OutputPath = 'C:\out\a\movie_dv.mp4' }
                [pscustomobject]@{ File = $fileB; OutputPath = 'C:\out\b\movie_dv.mp4' }
            )
            @(Get-OutputPathCollisionErrors -Entries $single).Count | Should -Be 0 -Because 'без коллизий ошибок нет'
        }
    }
}
