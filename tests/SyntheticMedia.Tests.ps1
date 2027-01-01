# Интеграционные Pester-тесты конвертера и инспектора на синтетических медиафайлах.

Describe 'Synthetic media integration' -Tag Integration {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot 'TestCommon.psm1') -Force

        try {
            [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        } catch { $null = $_ }

        $script:RepoRoot = Split-Path -Parent $PSScriptRoot
        $script:ConverterPath = Join-Path (Join-Path $script:RepoRoot 'scripts') 'Convert-DolbyVisionMp4.ps1'
        $script:InspectorPath = Join-Path (Join-Path $script:RepoRoot 'scripts') 'Get-DolbyVisionInfo.ps1'
        $script:MockRoot = Get-TestMockRoot

        $tools = Initialize-TestEnvironment
        $script:RealFfmpeg = $tools.Ffmpeg
        $script:RealFfprobe = $tools.Ffprobe

        $script:TempRoot = Join-Path $TestDrive ('dovi_media_tests_' + [guid]::NewGuid().ToString('N'))
        $script:TempFolderName = Split-Path -Leaf $script:TempRoot
        New-Item -ItemType Directory -Path $script:TempRoot -Force | Out-Null

        $multiMkv = Join-Path $script:TempRoot 'multi.mkv'
        $subtitleMkv = Join-Path $script:TempRoot 'subtitles.mkv'
        New-MultiAudioFixture -Path $multiMkv
        New-SubtitleFixture -Path $subtitleMkv
    }

    AfterAll {
        if ($script:TempRoot -and (Test-Path -LiteralPath $script:TempRoot)) {
            Remove-Item -LiteralPath $script:TempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }


    Context 'Базовые фикстуры, аудио, субтитры и инспектор' {
        It 'ffmpeg lavfi создаёт синтетические MKV с нужными дорожками' {
            ((Test-Path -LiteralPath $multiMkv)) | Should -BeTrue -Because 'нет multi.mkv'
            ((Test-Path -LiteralPath $subtitleMkv)) | Should -BeTrue -Because 'нет subtitles.mkv'

            $multiProbe = Get-RealProbe -File $multiMkv
            $multiVideo = @($multiProbe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
            $multiAudio = @($multiProbe.streams | Where-Object { $_.codec_type -eq 'audio' })
            $multiVideo.codec_name | Should -Be 'hevc' -Because 'видеокодек multi.mkv'
            $multiAudio.Count | Should -Be 3 -Because 'число аудиодорожек multi.mkv'
            (($multiAudio | ForEach-Object { $_.codec_name }) -join ',') | Should -Be 'aac,ac3,flac' -Because 'кодеки аудио multi.mkv'

            $subProbe = Get-RealProbe -File $subtitleMkv
            $subs = @($subProbe.streams | Where-Object { $_.codec_type -eq 'subtitle' })
            $subs.Count | Should -Be 1 -Because 'число субтитров subtitles.mkv'
            $subs[0].codec_name | Should -Be 'subrip' -Because 'кодек субтитров subtitles.mkv'
        }
        It 'MKV с несколькими аудиодорожками: совместимые копируются, FLAC → E-AC3' {
            $outDir = Join-Path $script:TempRoot 'out_multi'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir
            )
            $res.ExitCode | Should -Be 0 -Because (('конвертация multi.mkv') + '; вывод:' + "`n" + [string]$res.Output)

            $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
            ((Test-Path -LiteralPath $outFile)) | Should -BeTrue -Because 'выходной MP4 не создан'

            $probe = Get-RealProbe -File $outFile
            $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
            $audios = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' })
            $video.codec_name | Should -Be 'hevc' -Because 'видеокодек результата'
            $video.codec_tag_string | Should -Be 'hvc1' -Because 'тег HEVC без DV'
            $audios.Count | Should -Be 3 -Because 'число аудиодорожек результата'
            $audios[0].codec_name | Should -Be 'aac' -Because 'AAC скопирован'
            $audios[1].codec_name | Should -Be 'ac3' -Because 'AC3 скопирован'
            $audios[2].codec_name | Should -Be 'eac3' -Because 'FLAC перекодирован в E-AC3'
            ([int]$audios[2].channels) | Should -Be 2 -Because 'каналы E-AC3'
            $res.Output | Should -Match 'Проверка: OK' -Because 'строка пост-проверки'
        }
        It '-AudioBitrate применяется к E-AC3, AC3 и AAC' {
            $cases = @(
                @{ Audio = 'Eac3'; Bitrate = '512' },
                @{ Audio = 'Ac3'; Bitrate = '256' },
                @{ Audio = 'Aac'; Bitrate = '128' }
            )
            foreach ($case in $cases) {
                $outDir = Join-Path $script:TempRoot ('out_bitrate_' + $case.Audio.ToLower())
                $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                    '-Path', $multiMkv, '-OutDir', $outDir, '-Audio', $case.Audio,
                    '-AudioBitrate', $case.Bitrate, '-DryRun'
                )
                $res.ExitCode | Should -Be 0 -Because ((("DryRun с -Audio {0}" -f $case.Audio)) + '; вывод:' + "`n" + [string]$res.Output)
                $codec = $case.Audio.ToLower()
                $res.Output | Should -Match ("-c:a:0\s+{0}\b" -f [regex]::Escape($codec)) -Because ("кодек {0} в команде" -f $case.Audio)
                $res.Output | Should -Match ("-b:a:0\s+{0}k\b" -f $case.Bitrate) -Because ("битрейт {0} для {1}" -f $case.Bitrate, $case.Audio)
                ((Test-Path -LiteralPath $outDir)) | Should -BeFalse -Because 'DryRun не должен создавать OutDir'
            }
        }
        It '-AudioBitrate вне диапазона и превышение лимита AC3 дают понятные ошибки' {
            foreach ($bad in @('0', '-64', '1537')) {
                $outDir = Join-Path $script:TempRoot ('out_bad_bitrate_' + ($bad -replace '-', 'neg'))
                $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                    '-Path', $multiMkv, '-OutDir', $outDir, '-AudioBitrate', $bad, '-DryRun'
                )
                (($res.ExitCode -ne 0)) | Should -BeTrue -Because ("битрейт {0} должен отклоняться" -f $bad)
                $res.Output | Should -Match 'Audio\s*Bitrate' -Because ("ошибка упоминает параметр для {0}" -f $bad)
                ((Test-Path -LiteralPath $outDir)) | Should -BeFalse -Because 'неверный битрейт не должен создавать OutDir'
            }

            $outDirAc3 = Join-Path $script:TempRoot 'out_bad_ac3_bitrate'
            $resAc3 = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDirAc3, '-Audio', 'Ac3', '-AudioBitrate', '768', '-DryRun'
            )
            (($resAc3.ExitCode -ne 0)) | Should -BeTrue -Because 'AC3 с битрейтом 768 кбит/с должен отклоняться'
            $resAc3.Output | Should -Match '768.*AC3.*640' -Because 'понятная ошибка о лимите AC3'
            ((Test-Path -LiteralPath $outDirAc3)) | Should -BeFalse -Because 'ошибка AC3 не должна создавать OutDir'
        }
        It 'MKV с текстовыми субтитрами: subrip → mov_text с языком и названием' {
            $outDir = Join-Path $script:TempRoot 'out_subtitles'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $subtitleMkv, '-OutDir', $outDir
            )
            $res.ExitCode | Should -Be 0 -Because (('конвертация subtitles.mkv') + '; вывод:' + "`n" + [string]$res.Output)

            $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'subtitles_dv.mp4'
            ((Test-Path -LiteralPath $outFile)) | Should -BeTrue -Because 'выходной MP4 с субтитрами не создан'

            $probe = Get-RealProbe -File $outFile
            $subs = @($probe.streams | Where-Object { $_.codec_type -eq 'subtitle' })
            $subs.Count | Should -Be 1 -Because 'число субтитров результата'
            $subs[0].codec_name | Should -Be 'mov_text' -Because 'кодек субтитров результата'
            $subs[0].tags.language | Should -Be 'rus' -Because 'язык субтитров'

            $title = ''
            if ($subs[0].tags) {
                if ($subs[0].tags.title) { $title = [string]$subs[0].tags.title }
                elseif ($subs[0].tags.handler_name) { $title = [string]$subs[0].tags.handler_name }
            }
            $title | Should -Be 'Russian subtitles' -Because 'название субтитров'
        }
        It 'Инспектор в JSON: файл без DV, аудио и субтитры' {
            $res = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
                '-Path', $multiMkv, '-Json', '-NoDoviTool'
            )
            $res.ExitCode | Should -Be 0 -Because (('инспектор multi.mkv -Json') + '; вывод:' + "`n" + [string]$res.Output)
            $parsed = @(ConvertFrom-JsonOutput $res.Output)
            $parsed.Count | Should -Be 1 -Because 'число записей JSON'
            $info = $parsed[0]
            ([bool]$info.DolbyVision.HasDv) | Should -BeFalse -Because 'DV не должен обнаруживаться'
            ([string]$info.DolbyVision.DetectionStatus) | Should -Be 'disabled' -Because 'статус проверки при -NoDoviTool'
            (([bool]$info.DolbyVision.CheckIncomplete)) | Should -BeTrue -Because 'проверка с -NoDoviTool неполная'
            ([string]$info.LgVerdict) | Should -Match 'не проверен' -Because 'вердикт при отключённой проверке'
            (([string]$info.LgVerdict -notmatch 'без Dolby Vision')) | Should -BeTrue -Because 'вердикт не должен утверждать отсутствие DV'
            ((@($info.Warnings) -join '; ')) | Should -Match 'не проверено' -Because 'предупреждение о неполной проверке'
            ([string]$info.Video.Codec) | Should -Be 'hevc' -Because 'видеокодек в JSON'
            $infoAudios = @($info.Audios)
            $infoAudios.Count | Should -Be 3 -Because 'число аудио в JSON'
            (($infoAudios | ForEach-Object { $_.Codec }) -join ',') | Should -Be 'aac,ac3,flac' -Because 'кодеки аудио в JSON'
            ([bool]$infoAudios[2].Compatible) | Should -BeFalse -Because 'FLAC помечен несовместимым'
            (([bool]$info.HasIncompatibleAudio)) | Should -BeTrue -Because 'флаг несовместимого аудио'
            $infoSubtitles = @($info.Subtitles)
            $infoSubtitles.Count | Should -Be 0 -Because 'субтитров в JSON нет'

            $subRes = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
                '-Path', $subtitleMkv, '-Json', '-NoDoviTool'
            )
            $subRes.ExitCode | Should -Be 0 -Because (('инспектор subtitles.mkv -Json') + '; вывод:' + "`n" + [string]$subRes.Output)
            $subParsed = @(ConvertFrom-JsonOutput $subRes.Output)
            $subParsed.Count | Should -Be 1 -Because 'число записей JSON для субтитров'
            $subInfo = $subParsed[0]
            $subTracks = @($subInfo.Subtitles)
            $subTracks.Count | Should -Be 1 -Because 'число субтитров в JSON'
            ([string]$subTracks[0].Codec) | Should -Be 'subrip' -Because 'кодек субтитров в JSON'
            (([bool]$subTracks[0].Compatible)) | Should -BeTrue -Because 'SRT совместим с MP4'
            ([string]$subTracks[0].Mp4Action) | Should -Match 'mov_text' -Because 'действие для SRT'
        }
    }

    Context 'DryRun' {
        It '-DryRun печатает команды и не создаёт выходной файл' {
            $outDir = Join-Path $script:TempRoot 'out_dryrun'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir, '-DryRun'
            )
            $res.ExitCode | Should -Be 0 -Because (('DryRun multi.mkv') + '; вывод:' + "`n" + [string]$res.Output)
            $res.Output | Should -Match 'ffmpeg' -Because 'в выводе должна быть команда ffmpeg'
            $res.Output | Should -Match '\-c:v\s+copy' -Because 'в команде должно быть копирование видео'
            $res.Output | Should -Match 'multi_dv\..*\.tmp\.mp4' -Because 'в команде должен быть временный выходной файл'
            ((Test-Path -LiteralPath $outDir)) | Should -BeFalse -Because 'DryRun не должен создавать OutDir'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) | Should -BeFalse -Because 'DryRun не должен создавать MP4'
        }
        It '-DryRun не меняет файловую систему, кроме явно запрошенного лога' {
            $workDir = Join-Path $script:TempRoot 'dryrun_readonly'
            New-Item -ItemType Directory -Path $workDir -Force | Out-Null
            $inputCopy = Join-Path $workDir 'input.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $inputCopy
            $orphanDir = Join-Path $workDir '.dovi_tmp_old'
            New-Item -ItemType Directory -Path $orphanDir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $orphanDir 'source.hevc') -Value 'dummy'
            (Get-Item -LiteralPath $orphanDir).LastWriteTime = (Get-Date).AddHours(-48)
            (Get-Item -LiteralPath (Join-Path $orphanDir 'source.hevc')).LastWriteTime = (Get-Date).AddHours(-48)

            $before = Get-DirectorySnapshot $workDir
            $outDir = Join-Path $workDir 'out'
            $tempDir = Join-Path $workDir 'temp'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $inputCopy, '-OutDir', $outDir, '-TempDir', $tempDir, '-DryRun'
            )
            $res.ExitCode | Should -Be 0 -Because (('DryRun без побочных эффектов') + '; вывод:' + "`n" + [string]$res.Output)
            (Get-DirectorySnapshot $workDir) | Should -Be $before -Because 'DryRun не должен менять содержимое рабочей папки'
            ((Test-Path -LiteralPath $outDir)) | Should -BeFalse -Because 'DryRun не должен создавать OutDir'
            ((Test-Path -LiteralPath $tempDir)) | Should -BeFalse -Because 'DryRun не должен создавать TempDir'
            ((Test-Path -LiteralPath $orphanDir)) | Should -BeTrue -Because 'DryRun не должен удалять осиротевшие .dovi_tmp_*'

            $logPath = Join-Path $workDir 'dryrun.log'
            $resLog = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $inputCopy, '-OutDir', $outDir, '-DryRun', '-LogPath', $logPath
            )
            $resLog.ExitCode | Should -Be 0 -Because (('DryRun с явным логом') + '; вывод:' + "`n" + [string]$resLog.Output)
            ((Test-Path -LiteralPath $logPath)) | Should -BeTrue -Because 'Явно указанный -LogPath должен создавать лог'
            (Get-DirectorySnapshot $workDir -Exclude @('dryrun.log')) | Should -Be $before -Because 'DryRun с логом не должен менять остальные файлы'
        }
        It '-DryRun для Profile 7 не создаёт каталоги и не удаляет осиротевшие' {
            $workDir = Join-Path $script:TempRoot 'dryrun_p7_readonly'
            New-Item -ItemType Directory -Path $workDir -Force | Out-Null
            $inputCopy = Join-Path $workDir 'input.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $inputCopy
            $orphanDir = Join-Path $workDir '.dovi_tmp_old'
            New-Item -ItemType Directory -Path $orphanDir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $orphanDir 'source.hevc') -Value 'dummy'
            (Get-Item -LiteralPath $orphanDir).LastWriteTime = (Get-Date).AddHours(-48)
            (Get-Item -LiteralPath (Join-Path $orphanDir 'source.hevc')).LastWriteTime = (Get-Date).AddHours(-48)

            $inputFull = (Get-Item -LiteralPath $inputCopy).FullName
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'           = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE'     = $inputFull
                'GR_TEST_FFPROBE_INPUT_PROFILE'  = '7'
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '8'
            }
            $mockDirs = @(
                (Join-Path $script:MockRoot 'ffprobe'),
                (Join-Path $script:MockRoot 'dovi_tool')
            )

            $before = Get-DirectorySnapshot $workDir
            $outDir = Join-Path $workDir 'out'
            $tempDir = Join-Path $workDir 'temp'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $inputCopy, '-OutDir', $outDir, '-TempDir', $tempDir, '-DryRun'
            ) -MockDirs $mockDirs -Environment $envMap
            $res.ExitCode | Should -Be 0 -Because (('DryRun Profile 7') + '; вывод:' + "`n" + [string]$res.Output)
            $res.Output | Should -Match 'dovi_tool' -Because 'в выводе должна быть команда dovi_tool'
            (Get-DirectorySnapshot $workDir) | Should -Be $before -Because 'DryRun Profile 7 не должен менять рабочую папку'
            ((Test-Path -LiteralPath $outDir)) | Should -BeFalse -Because 'DryRun Profile 7 не должен создавать OutDir'
            ((Test-Path -LiteralPath $tempDir)) | Should -BeFalse -Because 'DryRun Profile 7 не должен создавать TempDir'
            ((Test-Path -LiteralPath $orphanDir)) | Should -BeTrue -Because 'DryRun Profile 7 не должен удалять осиротевшие .dovi_tmp_*'
        }
    }

    Context 'Дорожки, ошибки чтения и особые пути' {
        It '-AudioTracks выбирает указанные аудиодорожки' {
            $probe = Get-RealProbe -File $multiMkv
            $audios = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' })
            $idFirst = [int]$audios[0].index
            $idThird = [int]$audios[2].index

            $outDir = Join-Path $script:TempRoot 'out_tracks'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir, '-AudioTracks', ("{0},{1}" -f $idFirst, $idThird)
            )
            $res.ExitCode | Should -Be 0 -Because (('конвертация с -AudioTracks') + '; вывод:' + "`n" + [string]$res.Output)

            $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
            ((Test-Path -LiteralPath $outFile)) | Should -BeTrue -Because 'выходной MP4 с выбранными дорожками не создан'
            $outProbe = Get-RealProbe -File $outFile
            $outAudios = @($outProbe.streams | Where-Object { $_.codec_type -eq 'audio' })
            $outAudios.Count | Should -Be 2 -Because 'число выбранных аудиодорожек'
            (($outAudios | ForEach-Object { $_.codec_name }) -join ',') | Should -Be 'aac,eac3' -Because 'кодеки выбранных дорожек'
        }
        It 'Неверные ID аудио и субтитров дают понятные ошибки' {
            $outDirMissingAudio = Join-Path $script:TempRoot 'out_bad_audio_id'
            $resAudio = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDirMissingAudio, '-AudioTracks', '999'
            )
            (($resAudio.ExitCode -ne 0)) | Should -BeTrue -Because 'отсутствующий ID аудио должен давать ошибку'
            $resAudio.Output | Should -Match 'Аудиодорожка с ID 999 не найдена' -Because 'ошибка отсутствующего аудио'
            $resAudio.Output | Should -Match 'Доступные ID' -Because 'список доступных ID аудио'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outDirMissingAudio $script:TempFolderName) 'multi_dv.mp4'))) | Should -BeFalse -Because 'MP4 не должен создаваться'

            $outDirBadAudio = Join-Path $script:TempRoot 'out_bad_audio_token'
            $resBadAudio = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDirBadAudio, '-AudioTracks', 'abc'
            )
            (($resBadAudio.ExitCode -ne 0)) | Should -BeTrue -Because 'некорректный ID аудио должен давать ошибку'
            $resBadAudio.Output | Should -Match 'Некорректный ID аудиодорожки: abc' -Because 'ошибка формата аудио ID'

            $outDirMissingSub = Join-Path $script:TempRoot 'out_bad_sub_id'
            $resSub = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $subtitleMkv, '-OutDir', $outDirMissingSub, '-SubtitleTracks', '999'
            )
            (($resSub.ExitCode -ne 0)) | Should -BeTrue -Because 'отсутствующий ID субтитра должен давать ошибку'
            $resSub.Output | Should -Match 'Субтитр с ID 999 не найден' -Because 'ошибка отсутствующего субтитра'

            $outDirBadSub = Join-Path $script:TempRoot 'out_bad_sub_token'
            $resBadSub = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $subtitleMkv, '-OutDir', $outDirBadSub, '-SubtitleTracks', 'abc'
            )
            (($resBadSub.ExitCode -ne 0)) | Should -BeTrue -Because 'некорректный ID субтитра должен давать ошибку'
            $resBadSub.Output | Should -Match 'Некорректный ID субтитра: abc' -Because 'ошибка формата ID субтитра'
        }
        It 'Ошибки чтения: повреждённый файл и отсутствующий путь' {
            $brokenFile = Join-Path $script:TempRoot 'broken.mkv'
            Set-Content -LiteralPath $brokenFile -Value 'this is not a media file' -Encoding Ascii

            $outDir = Join-Path $script:TempRoot 'out_broken'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $brokenFile, '-OutDir', $outDir
            )
            (($res.ExitCode -ne 0)) | Should -BeTrue -Because 'повреждённый файл должен давать ошибку'
            $res.Output | Should -Match 'ffprobe не смог прочитать файл' -Because 'сообщение об ошибке чтения'
            $res.Output | Should -Match 'ОШИБКА:' -Because 'строка ошибки в выводе конвертера'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'broken_dv.mp4'))) | Should -BeFalse -Because 'MP4 для повреждённого файла не создаётся'

            $resInspector = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
                '-Path', $brokenFile, '-Json', '-NoDoviTool'
            )
            (($resInspector.ExitCode -ne 0)) | Should -BeTrue -Because 'инспектор должен вернуть ошибку для повреждённого файла'
            $brokenParsed = @(ConvertFrom-JsonOutput $resInspector.Output)
            $brokenParsed.Count | Should -Be 1 -Because 'одна запись об ошибке в JSON'
            (($null -ne $brokenParsed[0].PSObject.Properties['Error'])) | Should -BeTrue -Because 'в JSON должна быть ошибка'
            ([string]$brokenParsed[0].Error) | Should -Match 'ffprobe не смог прочитать файл' -Because 'ошибка чтения в JSON'

            $missingFile = Join-Path $script:TempRoot 'missing file.mkv'
            $resMissing = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
                '-Path', $missingFile, '-Json', '-NoDoviTool'
            )
            (($resMissing.ExitCode -ne 0)) | Should -BeTrue -Because 'инспектор должен вернуть ошибку для отсутствующего пути'
            $missingParsed = @(ConvertFrom-JsonOutput $resMissing.Output)
            $missingParsed.Count | Should -Be 1 -Because 'одна запись об отсутствующем пути'
            (($null -ne $missingParsed[0].PSObject.Properties['Error'])) | Should -BeTrue -Because 'в JSON должна быть ошибка пути'
        }
        It 'Пути с пробелами и кириллицей в конвертере и инспекторе' {
            $mediaDir = Join-Path $script:TempRoot 'Медиа с пробелами'
            New-Item -ItemType Directory -Path $mediaDir -Force | Out-Null
            $cyrInput = Join-Path $mediaDir 'Фильм с пробелами.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $cyrInput

            $outDir = Join-Path $script:TempRoot 'Результат с пробелами'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $cyrInput, '-OutDir', $outDir
            )
            $res.ExitCode | Should -Be 0 -Because (('конвертация файла с кириллицей и пробелами') + '; вывод:' + "`n" + [string]$res.Output)

            $outFile = Join-Path (Join-Path $outDir 'Медиа с пробелами') 'Фильм с пробелами_dv.mp4'
            ((Test-Path -LiteralPath $outFile)) | Should -BeTrue -Because 'выходной MP4 с кириллическим именем не создан'
            $outProbe = Get-RealProbe -File $outFile
            $outAudioCount = @($outProbe.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
            $outAudioCount | Should -Be 3 -Because 'аудиодорожки в результате'

            $inspectorRes = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
                '-Path', $cyrInput, '-Json', '-NoDoviTool'
            )
            $inspectorRes.ExitCode | Should -Be 0 -Because (('инспектор файла с кириллицей и пробелами') + '; вывод:' + "`n" + [string]$inspectorRes.Output)
            $parsed = @(ConvertFrom-JsonOutput $inspectorRes.Output)
            $parsed.Count | Should -Be 1 -Because 'одна запись JSON для файла с кириллицей'
            ([string]$parsed[0].Video.Codec) | Should -Be 'hevc' -Because 'видеокодек файла с кириллицей'
            $cyrAudios = @($parsed[0].Audios)
            $cyrAudios.Count | Should -Be 3 -Because 'аудиодорожки в JSON для файла с кириллицей'
        }
    }

    Context 'Dolby Vision' {
        It 'DV Profile 8: remux в MP4 с тегом dvh1 (мок ffprobe)' {
            $outDir = Join-Path $script:TempRoot 'out_dv_p8'
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'          = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE'    = $inputFull
                'GR_TEST_FFPROBE_INPUT_PROFILE' = '8'
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '8'
            }
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir
            ) -MockDirs @((Join-Path $script:MockRoot 'ffprobe')) -Environment $envMap
            $res.ExitCode | Should -Be 0 -Because (('конвертация Profile 8 с моком ffprobe') + '; вывод:' + "`n" + [string]$res.Output)
            $res.Output | Should -Match 'DOVI profile 8' -Because 'пост-проверка должна видеть Profile 8'

            $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
            ((Test-Path -LiteralPath $outFile)) | Should -BeTrue -Because 'выходной MP4 для Profile 8 не создан'
            $probe = Get-RealProbe -File $outFile
            $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
            $video.codec_name | Should -Be 'hevc' -Because 'видеокодек результата Profile 8'
            $video.codec_tag_string | Should -Be 'dvh1' -Because 'тег DV в MP4'
            $p8AudioCount = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
            $p8AudioCount | Should -Be 3 -Because 'аудиодорожки результата Profile 8'
        }
        It 'DV только по RPU без DOVI config: remux добавляет dovi_rpu и DOVI configuration record' {
            $outDir = Join-Path $script:TempRoot 'out_dv_rpu_only'
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $ffmpegLog = Join-Path $script:TempRoot 'ffmpeg_rpu.log'
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'           = $script:RealFfprobe
                'GR_TEST_REAL_FFMPEG'            = $script:RealFfmpeg
                'GR_TEST_FFPROBE_INPUT_FILE'     = $inputFull
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '8'
                'GR_TEST_DOVI_MODE'              = 'rpu'
                'GR_TEST_DOVI_RPU_PROFILE'       = '8'
                'GR_TEST_FFMPEG_LOG'             = $ffmpegLog
            }
            $mockDirs = @(
                (Join-Path $script:MockRoot 'ffprobe'),
                (Join-Path $script:MockRoot 'dovi_tool'),
                (Join-Path $script:MockRoot 'ffmpeg')
            )
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir
            ) -MockDirs $mockDirs -Environment $envMap
            $res.ExitCode | Should -Be 0 -Because (('remux DV, найденного только по RPU') + '; вывод:' + "`n" + [string]$res.Output)
            $res.Output | Should -Match 'Проверка: OK.*DOVI profile 8' -Because 'пост-проверка видит DOVI configuration record'
            $res.Output | Should -Match 'DV: Profile 8' -Because 'сводка содержит профиль из RPU'

            $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
            ((Test-Path -LiteralPath $outFile)) | Should -BeTrue -Because 'выходной MP4 для RPU-only DV не создан'
            $probe = Get-RealProbe -File $outFile
            $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
            $video.codec_tag_string | Should -Be 'dvh1' -Because 'тег DV в MP4 для RPU-only DV'

            ((Test-Path -LiteralPath $ffmpegLog)) | Should -BeTrue -Because 'ffmpeg не вызывался'
            $ffmpegText = Get-Content -LiteralPath $ffmpegLog -Raw
            $ffmpegText | Should -Match 'dovi_rpu=compression=none' -Because 'BSF dovi_rpu для DV без контейнерной записи'
            $ffmpegText | Should -Match '\-strict unofficial' -Because 'флаг -strict unofficial для RPU-only DV'
            $ffmpegText | Should -Match '\-tag:v dvh1' -Because 'тег dvh1 для RPU-only DV'
        }
        It 'Неполное определение DV: предупреждение и обработка как обычный HEVC без ложного «нет DV»' {
            $outDir = Join-Path $script:TempRoot 'out_dv_parse_failed'
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'       = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE' = $inputFull
                'GR_TEST_DOVI_MODE'          = 'parse_failed'
            }
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir
            ) -MockDirs @((Join-Path $script:MockRoot 'ffprobe'), (Join-Path $script:MockRoot 'dovi_tool')) -Environment $envMap
            $res.ExitCode | Should -Be 0 -Because (('обработка при ошибке определения DV') + '; вывод:' + "`n" + [string]$res.Output)
            $res.Output | Should -Match 'Наличие Dolby Vision не определено' -Because 'предупреждение о неполной проверке'
            $res.Output | Should -Match 'DV: не проверено \(error\)' -Because 'сводка не утверждает отсутствие DV'

            $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
            ((Test-Path -LiteralPath $outFile)) | Should -BeTrue -Because 'выходной MP4 при неполной проверке не создан'
            $probe = Get-RealProbe -File $outFile
            $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
            $video.codec_tag_string | Should -Be 'hvc1' -Because 'тег hvc1 при обработке как обычный HEVC'
        }
        It 'DV Profile вне 5/7/8: Auto завершается ошибкой без создания MP4' {
            $outDir = Join-Path $script:TempRoot 'out_dv_p4'
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'          = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE'    = $inputFull
                'GR_TEST_FFPROBE_INPUT_PROFILE' = '4'
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '4'
            }
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir
            ) -MockDirs @((Join-Path $script:MockRoot 'ffprobe')) -Environment $envMap
            (($res.ExitCode -ne 0)) | Should -BeTrue -Because 'Profile 4 должен давать ошибку'
            $res.Output | Should -Match 'Profile 4 не поддерживается LG' -Because 'ошибка содержит профиль'
            $res.Output | Should -Match 'Profile 5 и 8\.x' -Because 'ошибка перечисляет поддерживаемые профили'
            $res.Output | Should -Match 'Рекомендация' -Because 'ошибка содержит рекомендацию'
            (($res.Output -notmatch 'Проверка: OK')) | Should -BeTrue -Because 'неподдерживаемый профиль не должен получать OK'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) | Should -BeFalse -Because 'MP4 для Profile 4 не создаётся'
        }
        It 'Пост-проверка отклоняет неподдерживаемый профиль DV в результате' {
            $outDir = Join-Path $script:TempRoot 'out_dv_bad_output'
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'          = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE'    = $inputFull
                'GR_TEST_FFPROBE_INPUT_PROFILE' = '8'
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '4'
            }
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir
            ) -MockDirs @((Join-Path $script:MockRoot 'ffprobe')) -Environment $envMap
            (($res.ExitCode -ne 0)) | Should -BeTrue -Because 'неподдерживаемый профиль в результате должен давать ошибку'
            $res.Output | Should -Match 'Проверка выходного файла не пройдена' -Because 'сообщение о провале пост-проверки'
            $res.Output | Should -Match 'профиль Dolby Vision 4 не поддерживается LG' -Because 'пост-проверка называет профиль'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) | Should -BeFalse -Because 'некорректный MP4 должен удаляться'
            $leftover = @(Get-ChildItem -LiteralPath $outDir -Force -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -like '*.tmp.mp4' })
            $leftover.Count | Should -Be 0 -Because 'временный MP4 должен удаляться после провала проверки'
        }
        It 'Ошибка ffmpeg не оставляет временных файлов и сохраняет прежний результат с -Force' {
            $outDir = Join-Path $script:TempRoot 'out_ffmpeg_fail'
            $existingOut = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
            New-Item -ItemType Directory -Path (Split-Path -Parent $existingOut) -Force | Out-Null
            Set-Content -LiteralPath $existingOut -Value 'sentinel' -Encoding Ascii

            $envMap = @{
                'GR_TEST_REAL_FFMPEG' = $script:RealFfmpeg
                'GR_TEST_FFMPEG_FAIL' = '1'
            }
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir, '-Audio', 'Copy', '-Force'
            ) -MockDirs @((Join-Path $script:MockRoot 'ffmpeg')) -Environment $envMap
            (($res.ExitCode -ne 0)) | Should -BeTrue -Because 'сбой ffmpeg должен давать ошибку'
            ((Get-Content -LiteralPath $existingOut -Raw).Trim()) | Should -Be 'sentinel' -Because 'прежний MP4 должен сохраняться при сбое ffmpeg'
            $leftover = @(Get-ChildItem -LiteralPath $outDir -Force -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -like '*.tmp.mp4' })
            $leftover.Count | Should -Be 0 -Because 'временный MP4 должен удаляться после сбоя ffmpeg'
        }
        It 'Провал пост-проверки с -Force сохраняет прежний результат и не оставляет временных файлов' {
            $outDir = Join-Path $script:TempRoot 'out_verify_fail_force'
            $existingOut = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
            New-Item -ItemType Directory -Path (Split-Path -Parent $existingOut) -Force | Out-Null
            Set-Content -LiteralPath $existingOut -Value 'sentinel' -Encoding Ascii

            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'          = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE'    = $inputFull
                'GR_TEST_FFPROBE_INPUT_PROFILE' = '8'
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '4'
            }
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir, '-Force'
            ) -MockDirs @((Join-Path $script:MockRoot 'ffprobe')) -Environment $envMap
            (($res.ExitCode -ne 0)) | Should -BeTrue -Because 'некорректный результат должен давать ошибку'
            ((Get-Content -LiteralPath $existingOut -Raw).Trim()) | Should -Be 'sentinel' -Because 'прежний MP4 должен сохраняться при провале проверки'
            $leftover = @(Get-ChildItem -LiteralPath $outDir -Force -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -like '*.tmp.mp4' })
            $leftover.Count | Should -Be 0 -Because 'временный MP4 должен удаляться после провала проверки'
        }
        It 'DV Profile 7 + -Mode Remux: ошибка до обработки без создания файлов и каталогов' {
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'          = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE'    = $inputFull
                'GR_TEST_FFPROBE_INPUT_PROFILE' = '7'
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '8'
            }
            $variants = @(
                @{ Name = 'Remux'; ExtraArgs = @() }
                @{ Name = 'SkipVerify'; ExtraArgs = @('-SkipVerify') }
                @{ Name = 'DryRun'; ExtraArgs = @('-DryRun') }
            )
            foreach ($variant in $variants) {
                $outDir = Join-Path $script:TempRoot ('out_dv_p7_remux_' + $variant.Name)
                $tempDir = Join-Path $script:TempRoot ('temp_dv_p7_remux_' + $variant.Name)
                $convertArgs = @(
                    '-Path', $multiMkv, '-OutDir', $outDir, '-TempDir', $tempDir, '-Mode', 'Remux'
                ) + @($variant.ExtraArgs)
                $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments $convertArgs `
                    -MockDirs @((Join-Path $script:MockRoot 'ffprobe')) -Environment $envMap
                (($res.ExitCode -ne 0)) | Should -BeTrue -Because ("Profile 7 в режиме Remux ({0}) должен давать ошибку" -f $variant.Name)
                $res.Output | Should -Match 'Profile 7' -Because ("ошибка должна называть профиль ({0})" -f $variant.Name)
                $res.Output | Should -Match 'Auto' -Because ("ошибка должна предлагать Auto ({0})" -f $variant.Name)
                $res.Output | Should -Match 'P7ToP81' -Because ("ошибка должна предлагать P7ToP81 ({0})" -f $variant.Name)
                (($res.Output -notmatch 'Предупреждение: Profile 7')) | Should -BeTrue -Because ("не должно быть предупреждения о remux Profile 7 ({0})" -f $variant.Name)
                ((Test-Path -LiteralPath $outDir)) | Should -BeFalse -Because ("OutDir не должен создаваться ({0})" -f $variant.Name)
                ((Test-Path -LiteralPath $tempDir)) | Should -BeFalse -Because ("TempDir не должен создаваться ({0})" -f $variant.Name)
                ((Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) | Should -BeFalse -Because ("выходной MP4 не должен создаваться ({0})" -f $variant.Name)
            }
        }
        It 'P7ToP81 без dovi_tool: ошибка до создания каталогов и извлечения HEVC' {
            $workDir = Join-Path $script:TempRoot 'out_dv_p7_no_dovi'
            $outDir = Join-Path $workDir 'out'
            $tempDir = Join-Path $workDir 'temp'
            $ffmpegLog = Join-Path $script:TempRoot 'ffmpeg_p7_no_dovi.log'
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $isolatedPath = @(
                (Join-Path $script:MockRoot 'ffmpeg'),
                (Join-Path $script:MockRoot 'ffprobe')
            ) -join ';'
            $envMap = @{
                'PATH'                           = $isolatedPath
                'GR_TEST_REAL_FFMPEG'            = $script:RealFfmpeg
                'GR_TEST_REAL_FFPROBE'           = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE'     = $inputFull
                'GR_TEST_FFPROBE_INPUT_PROFILE'  = '7'
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '8'
                'GR_TEST_FFMPEG_LOG'             = $ffmpegLog
            }
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir, '-TempDir', $tempDir, '-Mode', 'P7ToP81'
            ) -Environment $envMap
            (($res.ExitCode -ne 0)) | Should -BeTrue -Because 'P7ToP81 без dovi_tool должен давать ошибку'
            $res.Output | Should -Match 'dovi_tool' -Because 'ошибка должна упоминать dovi_tool'
            $res.Output | Should -Match 'Profile 7' -Because 'ошибка должна упоминать Profile 7'
            ((Test-Path -LiteralPath $outDir)) | Should -BeFalse -Because 'OutDir не должен создаваться'
            ((Test-Path -LiteralPath $tempDir)) | Should -BeFalse -Because 'TempDir не должен создаваться'
            if (Test-Path -LiteralPath $ffmpegLog) {
                $logText = Get-Content -LiteralPath $ffmpegLog -Raw
                (($logText -notmatch 'source\.hevc')) | Should -BeTrue -Because 'извлечение HEVC не должно запускаться'
                (($logText -notmatch '\.dovi_tmp_')) | Should -BeTrue -Because 'временный каталог не должен создаваться'
            }
        }
        It 'P7ToP81 с Profile 5/8: ошибка без создания каталогов' {
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $mockDirs = @(
                (Join-Path $script:MockRoot 'ffprobe'),
                (Join-Path $script:MockRoot 'dovi_tool')
            )
            foreach ($dvProfile in @('5', '8')) {
                $outDir = Join-Path $script:TempRoot ('out_dv_p7_mode_p' + $dvProfile)
                $tempDir = Join-Path $script:TempRoot ('temp_dv_p7_mode_p' + $dvProfile)
                $envMap = @{
                    'GR_TEST_REAL_FFPROBE'           = $script:RealFfprobe
                    'GR_TEST_FFPROBE_INPUT_FILE'     = $inputFull
                    'GR_TEST_FFPROBE_INPUT_PROFILE'  = $dvProfile
                    'GR_TEST_FFPROBE_OUTPUT_PROFILE' = $dvProfile
                }
                $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                    '-Path', $multiMkv, '-OutDir', $outDir, '-TempDir', $tempDir, '-Mode', 'P7ToP81'
                ) -MockDirs $mockDirs -Environment $envMap
                (($res.ExitCode -ne 0)) | Should -BeTrue -Because ("P7ToP81 с Profile {0} должен давать ошибку" -f $dvProfile)
                $res.Output | Should -Match 'P7ToP81 требует Dolby Vision Profile 7' -Because ("сообщение о неверном профиле ({0})" -f $dvProfile)
                $res.Output | Should -Match ("Profile {0}" -f $dvProfile) -Because ("ошибка называет обнаруженный профиль ({0})" -f $dvProfile)
                ((Test-Path -LiteralPath $outDir)) | Should -BeFalse -Because ("OutDir не должен создаваться (Profile {0})" -f $dvProfile)
                ((Test-Path -LiteralPath $tempDir)) | Should -BeFalse -Because ("TempDir не должен создаваться (Profile {0})" -f $dvProfile)
            }
        }
        It 'Существующий выходной файл не скрывает несовместимость режима с профилем' {
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $mockDirs = @(
                (Join-Path $script:MockRoot 'ffprobe'),
                (Join-Path $script:MockRoot 'dovi_tool')
            )
            foreach ($dvProfile in @('5', '8')) {
                $outDir = Join-Path $script:TempRoot ('out_existing_wrong_mode_p' + $dvProfile)
                $existingOut = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
                New-Item -ItemType Directory -Path (Split-Path -Parent $existingOut) -Force | Out-Null
                Set-Content -LiteralPath $existingOut -Value 'sentinel' -Encoding Ascii
                $envMap = @{
                    'GR_TEST_REAL_FFPROBE'           = $script:RealFfprobe
                    'GR_TEST_FFPROBE_INPUT_FILE'     = $inputFull
                    'GR_TEST_FFPROBE_INPUT_PROFILE'  = $dvProfile
                    'GR_TEST_FFPROBE_OUTPUT_PROFILE' = $dvProfile
                }
                $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                    '-Path', $multiMkv, '-OutDir', $outDir, '-Mode', 'P7ToP81'
                ) -MockDirs $mockDirs -Environment $envMap
                (($res.ExitCode -ne 0)) | Should -BeTrue -Because ("несовместимый режим с Profile {0} должен давать ошибку" -f $dvProfile)
                $res.Output | Should -Match 'P7ToP81 требует Dolby Vision Profile 7' -Because ("ошибка режима при существующем файле ({0})" -f $dvProfile)
                (($res.Output -notmatch 'Пропуск \(уже есть\)')) | Should -BeTrue -Because ("не должно быть пропуска существующего файла ({0})" -f $dvProfile)
                ((Get-Content -LiteralPath $existingOut -Raw).Trim()) | Should -Be 'sentinel' -Because ("существующий файл не должен меняться ({0})" -f $dvProfile)
            }
        }
        It 'DV Profile 7: dovi_tool, dovi_rpu bsf и очистка временных файлов' {
            $outDir = Join-Path $script:TempRoot 'out_dv_p7'
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $doviLog = Join-Path $script:TempRoot 'dovi_tool.log'
            $ffmpegLog = Join-Path $script:TempRoot 'ffmpeg.log'
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'          = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE'    = $inputFull
                'GR_TEST_FFPROBE_INPUT_PROFILE' = '7'
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '8'
                'GR_TEST_REAL_FFMPEG'           = $script:RealFfmpeg
                'GR_TEST_DOVI_LOG'              = $doviLog
                'GR_TEST_FFMPEG_LOG'            = $ffmpegLog
            }
            $mockDirs = @(
                (Join-Path $script:MockRoot 'ffprobe'),
                (Join-Path $script:MockRoot 'dovi_tool'),
                (Join-Path $script:MockRoot 'ffmpeg')
            )
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir
            ) -MockDirs $mockDirs -Environment $envMap
            $res.ExitCode | Should -Be 0 -Because (('конвертация Profile 7 с моками') + '; вывод:' + "`n" + [string]$res.Output)
            $res.Output | Should -Match 'DOVI profile 8' -Because 'пост-проверка должна видеть Profile 8'
            $res.Output | Should -Match 'Этап 1/4: Извлечение HEVC' -Because 'этап извлечения HEVC'
            $res.Output | Should -Match 'Этап 2/4: dovi_tool: Profile 7 -> Profile 8\.1' -Because 'этап dovi_tool'
            $res.Output | Should -Match 'Этап 3/4: Сборка MP4' -Because 'этап сборки MP4'
            $res.Output | Should -Match 'Этап 4/4: Проверка результата' -Because 'этап проверки результата'

            $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
            ((Test-Path -LiteralPath $outFile)) | Should -BeTrue -Because 'выходной MP4 для Profile 7 не создан'
            $probe = Get-RealProbe -File $outFile
            $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
            $video.codec_name | Should -Be 'hevc' -Because 'видеокодек результата Profile 7'
            $video.codec_tag_string | Should -Be 'dvh1' -Because 'тег DV в MP4 после Profile 7'
            $p7AudioCount = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
            $p7AudioCount | Should -Be 3 -Because 'аудиодорожки результата Profile 7'

            ((Test-Path -LiteralPath $doviLog)) | Should -BeTrue -Because 'dovi_tool не вызывался'
            $doviText = Get-Content -LiteralPath $doviLog -Raw
            $doviText | Should -Match '\-m 2 convert --discard' -Because 'аргументы dovi_tool для P7 → P8.1'
            $doviText | Should -Match 'source\.hevc' -Because 'входной HEVC для dovi_tool'
            $doviText | Should -Match 'p81\.hevc' -Because 'выходной HEVC для dovi_tool'

            ((Test-Path -LiteralPath $ffmpegLog)) | Should -BeTrue -Because 'ffmpeg не вызывался'
            $ffmpegText = Get-Content -LiteralPath $ffmpegLog -Raw
            $ffmpegText | Should -Match 'dovi_rpu=compression=none' -Because 'BSF dovi_rpu при сборке MP4'
            $ffmpegText | Should -Match '\-strict unofficial' -Because 'флаг -strict unofficial'
            $ffmpegText | Should -Match '\-tag:v dvh1' -Because 'тег dvh1 при сборке MP4'

            $leftoverTemp = @(Get-ChildItem -LiteralPath $outDir -Force -Recurse -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -like '.dovi_tmp_*' })
            $leftoverTemp.Count | Should -Be 0 -Because 'временные каталоги .dovi_tmp_* должны удаляться'
            $leftoverHevc = @(Get-ChildItem -LiteralPath $outDir -Force -Recurse -Filter '*.hevc' -ErrorAction SilentlyContinue)
            $leftoverHevc.Count | Should -Be 0 -Because 'временные HEVC-файлы должны удаляться'
        }
    }

    Context 'Пакетная обработка и пути' {
        It 'Конвертер: несколько файлов и папка с -Recurse' {
            $multiDir = Join-Path $script:TempRoot 'Мультифайлы с пробелами'
            $nestedDir = Join-Path $multiDir 'Вложенная папка'
            New-Item -ItemType Directory -Path $nestedDir -Force | Out-Null
            $firstMkv = Join-Path $multiDir 'Первый файл.mkv'
            $secondMkv = Join-Path $nestedDir 'Второй файл.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $firstMkv
            Copy-Item -LiteralPath $subtitleMkv -Destination $secondMkv

            $outMulti = Join-Path $script:TempRoot 'Результат мультифайлов'
            $resMulti = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                $firstMkv, $secondMkv, '-OutDir', $outMulti, '-Audio', 'Copy'
            )
            $resMulti.ExitCode | Should -Be 0 -Because (('конвертация нескольких файлов') + '; вывод:' + "`n" + [string]$resMulti.Output)
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outMulti 'Мультифайлы с пробелами') 'Первый файл_dv.mp4'))) | Should -BeTrue -Because 'нет результата для первого файла'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outMulti 'Вложенная папка') 'Второй файл_dv.mp4'))) | Should -BeTrue -Because 'нет результата для второго файла'

            $outFolder = Join-Path $script:TempRoot 'Результат папки'
            $resFolder = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                $multiDir, '-OutDir', $outFolder, '-Recurse', '-Audio', 'Copy'
            )
            $resFolder.ExitCode | Should -Be 0 -Because (('рекурсивная конвертация папки') + '; вывод:' + "`n" + [string]$resFolder.Output)
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outFolder 'Мультифайлы с пробелами') 'Первый файл_dv.mp4'))) | Should -BeTrue -Because 'нет результата верхнего уровня'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outFolder 'Мультифайлы с пробелами') 'Вложенная папка\Второй файл_dv.mp4'))) | Should -BeTrue -Because 'нет вложенного результата'
        }
        It 'Конвертер: одинаковые имена из разных папок разводятся по папкам-источникам' {
            $sourceA = Join-Path $script:TempRoot 'Источник A'
            $sourceB = Join-Path $script:TempRoot 'Источник B'
            New-Item -ItemType Directory -Path $sourceA, $sourceB -Force | Out-Null
            $fileA = Join-Path $sourceA 'movie.mkv'
            $fileB = Join-Path $sourceB 'movie.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $fileA
            Copy-Item -LiteralPath $subtitleMkv -Destination $fileB

            $outDir = Join-Path $script:TempRoot 'out_collision_resolved'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                $fileA, $fileB, '-OutDir', $outDir, '-Audio', 'Copy'
            )
            $res.ExitCode | Should -Be 0 -Because (('конвертация одинаковых имён из разных папок') + '; вывод:' + "`n" + [string]$res.Output)
            $outA = Join-Path (Join-Path $outDir 'Источник A') 'movie_dv.mp4'
            $outB = Join-Path (Join-Path $outDir 'Источник B') 'movie_dv.mp4'
            ((Test-Path -LiteralPath $outA)) | Should -BeTrue -Because 'нет результата из папки A'
            ((Test-Path -LiteralPath $outB)) | Should -BeTrue -Because 'нет результата из папки B'
            $res.Output | Should -Match 'Готово: успешно 2, пропущено 0, ошибок 0' -Because 'сводка без пропусков и ошибок'
        }
        It 'Конвертер: оставшиеся коллизии путей дают ошибку до обработки' {
            $rootA = Join-Path $script:TempRoot 'collision_root_a'
            $rootB = Join-Path $script:TempRoot 'collision_root_b'
            $dirA = Join-Path $rootA 'Same'
            $dirB = Join-Path $rootB 'Same'
            New-Item -ItemType Directory -Path $dirA, $dirB -Force | Out-Null
            $fileA = Join-Path $dirA 'movie.mkv'
            $fileB = Join-Path $dirB 'movie.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $fileA
            Copy-Item -LiteralPath $multiMkv -Destination $fileB

            $outDir = Join-Path $script:TempRoot 'out_collision_error'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                $fileA, $fileB, '-OutDir', $outDir, '-Audio', 'Copy'
            )
            (($res.ExitCode -ne 0)) | Should -BeTrue -Because 'коллизия путей должна давать ошибку'
            $res.Output | Should -Match 'Конфликт итоговых путей' -Because 'понятное сообщение о коллизии'
            $res.Output | Should -Match 'Готово: успешно 0, пропущено 0, ошибок 2' -Because 'коллизии учитываются как ошибки'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outDir 'Same') 'movie_dv.mp4'))) | Should -BeFalse -Because 'при коллизии MP4 не создаётся'
        }
        It 'Конвертер: пропуск существующего результата учитывается в сводке' {
            $outDir = Join-Path $script:TempRoot 'out_skip_summary'
            $first = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir, '-Audio', 'Copy'
            )
            $first.ExitCode | Should -Be 0 -Because (('первая конвертация для проверки пропуска') + '; вывод:' + "`n" + [string]$first.Output)
            $expectedOut = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
            ((Test-Path -LiteralPath $expectedOut)) | Should -BeTrue -Because 'нет результата первой конвертации'

            $second = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir, '-Audio', 'Copy'
            )
            $second.ExitCode | Should -Be 0 -Because (('повторный запуск без -Force') + '; вывод:' + "`n" + [string]$second.Output)
            $second.Output | Should -Match 'Пропуск \(уже есть\)' -Because 'сообщение о пропуске существующего файла'
            $second.Output | Should -Match 'Готово: успешно 0, пропущено 1, ошибок 0' -Because 'пропуск учитывается отдельно от успеха'
            (($second.Output -notmatch 'Файл обработан успешно')) | Should -BeTrue -Because 'пропущенный файл не должен считаться успешным'
        }
    }

    Context 'BAT-обёртки' {
        It 'Convert-DV.bat через cmd.exe: файлы, папка, параметры и отсутствие -Force по умолчанию' {
            $scriptsDir = Join-Path $script:RepoRoot 'scripts'
            $convertBat = Join-Path $scriptsDir 'Convert-DV.bat'
            $batDir = Join-Path $script:TempRoot 'BAT тест'
            $batNested = Join-Path $batDir 'Подпапка'
            New-Item -ItemType Directory -Path $batNested -Force | Out-Null
            $batFirst = Join-Path $batDir 'First file.mkv'
            $batSecond = Join-Path $batNested 'Второй файл.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $batFirst
            Copy-Item -LiteralPath $subtitleMkv -Destination $batSecond

            $batOut = Join-Path $script:TempRoot 'BAT out with spaces'
            $resFiles = Invoke-CmdCapture -BatchPath $convertBat -Arguments @(
                $batFirst, $batSecond, '-OutDir', $batOut, '-Audio', 'Copy'
            )
            $resFiles.ExitCode | Should -Be 0 -Because (('Convert-DV.bat с несколькими файлами') + '; вывод:' + "`n" + [string]$resFiles.Output)
            $firstOut = Join-Path (Join-Path $batOut 'BAT тест') 'First file_dv.mp4'
            $secondOut = Join-Path (Join-Path $batOut 'Подпапка') 'Второй файл_dv.mp4'
            ((Test-Path -LiteralPath $firstOut)) | Should -BeTrue -Because 'BAT не создал результат для первого файла'
            ((Test-Path -LiteralPath $secondOut)) | Should -BeTrue -Because 'BAT не создал результат для второго файла'

            $batFolderOut = Join-Path $script:TempRoot 'BAT folder out'
            $resFolder = Invoke-CmdCapture -BatchPath $convertBat -Arguments @(
                $batDir, '-OutDir', $batFolderOut, '-Audio', 'Copy'
            )
            $resFolder.ExitCode | Should -Be 0 -Because (('Convert-DV.bat с папкой') + '; вывод:' + "`n" + [string]$resFolder.Output)
            ((Test-Path -LiteralPath (Join-Path (Join-Path $batFolderOut 'BAT тест') 'First file_dv.mp4'))) | Should -BeTrue -Because 'BAT не обработал файл верхнего уровня'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $batFolderOut 'BAT тест') 'Подпапка\Второй файл_dv.mp4'))) | Should -BeTrue -Because 'BAT не передал -Recurse для папки'
        }
        It 'Convert-DV.bat: DV_EXTRA_ARGS и перезапись только с -Force' {
            $scriptsDir = Join-Path $script:RepoRoot 'scripts'
            $convertBat = Join-Path $scriptsDir 'Convert-DV.bat'
            $batOut = Join-Path $script:TempRoot 'BAT env out with spaces'
            $batInput = Join-Path $script:TempRoot 'BAT env input.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $batInput

            $resEnv = Invoke-CmdCapture -BatchPath $convertBat -Arguments @($batInput) -Environment @{
                'DV_EXTRA_ARGS' = ('-OutDir "{0}" -Audio Copy' -f $batOut)
            }
            $resEnv.ExitCode | Should -Be 0 -Because (('Convert-DV.bat с DV_EXTRA_ARGS') + '; вывод:' + "`n" + [string]$resEnv.Output)
            $envOut = Join-Path (Join-Path $batOut $script:TempFolderName) 'BAT env input_dv.mp4'
            ((Test-Path -LiteralPath $envOut)) | Should -BeTrue -Because 'DV_EXTRA_ARGS с -OutDir не применён'

            Set-Content -LiteralPath $envOut -Value 'sentinel' -Encoding Ascii
            $resSkip = Invoke-CmdCapture -BatchPath $convertBat -Arguments @($batInput) -Environment @{
                'DV_EXTRA_ARGS' = ('-OutDir "{0}" -Audio Copy' -f $batOut)
            }
            $resSkip.ExitCode | Should -Be 0 -Because (('Convert-DV.bat без -Force') + '; вывод:' + "`n" + [string]$resSkip.Output)
            ((Get-Content -LiteralPath $envOut -Raw).Trim()) | Should -Be 'sentinel' -Because 'без -Force существующий файл должен пропускаться'

            $resForce = Invoke-CmdCapture -BatchPath $convertBat -Arguments @(
                $batInput, '-OutDir', $batOut, '-Audio', 'Copy', '-Force'
            )
            $resForce.ExitCode | Should -Be 0 -Because (('Convert-DV.bat с -Force') + '; вывод:' + "`n" + [string]$resForce.Output)
            (((Get-Content -LiteralPath $envOut -Raw).Trim() -ne 'sentinel')) | Should -BeTrue -Because 'с -Force результат должен перезаписываться'
        }
        It 'Get-DV.bat через cmd.exe: несколько файлов, папка и DV_EXTRA_ARGS' {
            $scriptsDir = Join-Path $script:RepoRoot 'scripts'
            $getBat = Join-Path $scriptsDir 'Get-DV.bat'
            $inspectDir = Join-Path $script:TempRoot 'Инспектор BAT'
            $inspectNested = Join-Path $inspectDir 'Sub'
            New-Item -ItemType Directory -Path $inspectNested -Force | Out-Null
            $inspectFirst = Join-Path $inspectDir 'first.mkv'
            $inspectSecond = Join-Path $inspectNested 'second.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $inspectFirst
            Copy-Item -LiteralPath $subtitleMkv -Destination $inspectSecond

            $resMulti = Invoke-CmdCapture -BatchPath $getBat -Arguments @($inspectFirst, $inspectSecond) -Environment @{
                'DV_EXTRA_ARGS' = '-Json -NoDoviTool'
            }
            $resMulti.ExitCode | Should -Be 0 -Because (('Get-DV.bat с несколькими файлами') + '; вывод:' + "`n" + [string]$resMulti.Output)
            ([regex]::Matches($resMulti.Output, '"Path"').Count) | Should -Be 2 -Because 'в JSON-выводе должно быть два файла'

            $resFolder = Invoke-CmdCapture -BatchPath $getBat -Arguments @($inspectDir) -Environment @{
                'DV_EXTRA_ARGS' = '-Json -NoDoviTool'
            }
            $resFolder.ExitCode | Should -Be 0 -Because (('Get-DV.bat с папкой') + '; вывод:' + "`n" + [string]$resFolder.Output)
            ([regex]::Matches($resFolder.Output, '"Path"').Count) | Should -Be 2 -Because 'папка должна обходиться рекурсивно'
        }
        It 'BAT-обёртки: спецсимволы в путях и отсутствие дублирования -Recurse' {
            $scriptsDir = Join-Path $script:RepoRoot 'scripts'
            $convertBat = Join-Path $scriptsDir 'Convert-DV.bat'
            $getBat = Join-Path $scriptsDir 'Get-DV.bat'
            $specialDir = Join-Path $script:TempRoot 'BAT & 100% ! ^ (special)'
            $specialNested = Join-Path $specialDir 'Sub & 50% ! ^ (nested)'
            New-Item -ItemType Directory -Path $specialNested -Force | Out-Null
            $specialFirst = Join-Path $specialDir 'First & 50% ! ^ (1).mkv'
            $specialSecond = Join-Path $specialNested 'Second & 25% ! ^ (2).mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $specialFirst
            Copy-Item -LiteralPath $subtitleMkv -Destination $specialSecond

            $specialOut = Join-Path $script:TempRoot 'BAT out & 100% ! ^ (special)'
            $resConvert = Invoke-CmdCapture -BatchPath $convertBat -Arguments @(
                $specialDir, '-OutDir', $specialOut, '-Audio', 'Copy', '-Recurse'
            ) -Environment @{
                'DV_NO_PAUSE' = '1'
            } -KeepStdinOpen -TimeoutSeconds 120
            ($resConvert.TimedOut) | Should -BeFalse -Because 'Convert-DV.bat не завершился при DV_NO_PAUSE=1'
            $resConvert.ExitCode | Should -Be 0 -Because (('Convert-DV.bat со спецсимволами и явным -Recurse') + '; вывод:' + "`n" + [string]$resConvert.Output)
            $firstOut = Join-Path (Join-Path $specialOut 'BAT & 100% ! ^ (special)') 'First & 50% ! ^ (1)_dv.mp4'
            $secondOut = Join-Path (Join-Path (Join-Path $specialOut 'BAT & 100% ! ^ (special)') 'Sub & 50% ! ^ (nested)') 'Second & 25% ! ^ (2)_dv.mp4'
            ((Test-Path -LiteralPath $firstOut)) | Should -BeTrue -Because 'BAT не создал результат для файла верхнего уровня со спецсимволами'
            ((Test-Path -LiteralPath $secondOut)) | Should -BeTrue -Because 'BAT не создал результат для вложенного файла со спецсимволами'

            $resGet = Invoke-CmdCapture -BatchPath $getBat -Arguments @($specialDir) -Environment @{
                'DV_NO_PAUSE'   = '1'
                'DV_EXTRA_ARGS' = '-Recurse -Json -NoDoviTool'
            } -KeepStdinOpen -TimeoutSeconds 120
            ($resGet.TimedOut) | Should -BeFalse -Because 'Get-DV.bat не завершился при DV_NO_PAUSE=1'
            $resGet.ExitCode | Should -Be 0 -Because (('Get-DV.bat со спецсимволами и -Recurse в DV_EXTRA_ARGS') + '; вывод:' + "`n" + [string]$resGet.Output)
            ([regex]::Matches($resGet.Output, '"Path"').Count) | Should -Be 2 -Because 'папка со спецсимволами должна обходиться рекурсивно без дублирования -Recurse'
        }
        It 'BAT-обёртки: DV_NO_PAUSE отключает ожидание клавиши' {
            $scriptsDir = Join-Path $script:RepoRoot 'scripts'
            $convertBat = Join-Path $scriptsDir 'Convert-DV.bat'
            $getBat = Join-Path $scriptsDir 'Get-DV.bat'
            $inputFile = Join-Path $script:TempRoot 'BAT no pause input.mkv'
            Copy-Item -LiteralPath $multiMkv -Destination $inputFile

            $resConvert = Invoke-CmdCapture -BatchPath $convertBat -Arguments @(
                $inputFile, '-DryRun'
            ) -Environment @{
                'DV_NO_PAUSE' = '1'
            } -KeepStdinOpen -TimeoutSeconds 30
            ($resConvert.TimedOut) | Should -BeFalse -Because 'Convert-DV.bat ждал нажатия клавиши при DV_NO_PAUSE=1'
            $resConvert.ExitCode | Should -Be 0 -Because (('Convert-DV.bat с DV_NO_PAUSE=1') + '; вывод:' + "`n" + [string]$resConvert.Output)

            $resGet = Invoke-CmdCapture -BatchPath $getBat -Arguments @(
                $inputFile, '-NoDoviTool'
            ) -Environment @{
                'DV_NO_PAUSE' = '1'
            } -KeepStdinOpen -TimeoutSeconds 30
            ($resGet.TimedOut) | Should -BeFalse -Because 'Get-DV.bat ждал нажатия клавиши при DV_NO_PAUSE=1'
            $resGet.ExitCode | Should -Be 0 -Because (('Get-DV.bat с DV_NO_PAUSE=1') + '; вывод:' + "`n" + [string]$resGet.Output)
        }
    }

    Context 'Логирование и режимы консоли' {
        It 'Логирование: -LogDir и -LogPath сохраняют параметры, версии, команды, этапы и итог' {
            $logDir = Join-Path $script:TempRoot 'Логи конвертации'
            $logOutDir = Join-Path $script:TempRoot 'out_logging'
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $logOutDir, '-LogDir', $logDir
            )
            $res.ExitCode | Should -Be 0 -Because (('конвертация с -LogDir') + '; вывод:' + "`n" + [string]$res.Output)
            $res.Output | Should -Match 'Лог: ' -Because 'в выводе должен быть путь к логу'

            $logFiles = @(Get-ChildItem -LiteralPath $logDir -Filter '*.log' -File)
            $logFiles.Count | Should -Be 1 -Because 'в -LogDir должен создаваться один лог'
            $logText = Get-Content -LiteralPath $logFiles[0].FullName -Raw
            $logText | Should -Match '=== LG Dolby Vision Converter ===' -Because 'заголовок лога'
            $logText | Should -Match '-Path: ' -Because 'параметр Path в логе'
            $logText | Should -Match '-LogDir: ' -Because 'параметр LogDir в логе'
            $logText | Should -Match 'Версии инструментов:' -Because 'раздел версий инструментов'
            $logText | Should -Match 'ffmpeg: .*\[OK\]' -Because 'версия ffmpeg в логе'
            $logText | Should -Match 'ffprobe: .*\[OK\]' -Because 'версия ffprobe в логе'
            $logText | Should -Match 'dovi_tool: ' -Because 'версия dovi_tool в логе'
            $logText | Should -Match 'Этап 1/2: Сборка MP4' -Because 'этап сборки MP4 в логе'
            $logText | Should -Match 'Этап 2/2: Проверка результата' -Because 'этап проверки в логе'
            $logText | Should -Match 'Команда: ".*ffmpeg' -Because 'команда ffmpeg в логе'
            $logText | Should -Match '\| Output #0' -Because 'вывод ffmpeg в логе'
            $logText | Should -Match 'Результат: успешно' -Because 'итог по файлу в логе'
            $logText | Should -Match '\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\]' -Because 'временные метки в логе'

            $explicitLog = Join-Path $script:TempRoot 'explicit-converter.log'
            $explicitOutDir = Join-Path $script:TempRoot 'out_logging_explicit'
            $resExplicit = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $explicitOutDir, '-LogPath', $explicitLog
            )
            $resExplicit.ExitCode | Should -Be 0 -Because (('конвертация с -LogPath') + '; вывод:' + "`n" + [string]$resExplicit.Output)
            ((Test-Path -LiteralPath $explicitLog)) | Should -BeTrue -Because 'лог по -LogPath не создан'
            $explicitText = Get-Content -LiteralPath $explicitLog -Raw
            $explicitText | Should -Match 'Этап 1/2: Сборка MP4' -Because 'этапы в явном логе'
            $explicitText | Should -Match 'Готово: успешно 1, пропущено 0, ошибок 0' -Because 'итог запуска в явном логе'

            $resBoth = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $explicitOutDir, '-LogPath', $explicitLog, '-LogDir', $logDir
            )
            (($resBoth.ExitCode -ne 0)) | Should -BeTrue -Because 'одновременные -LogPath и -LogDir должны давать ошибку'
            $resBoth.Output | Should -Match 'Нельзя одновременно указывать -LogPath и -LogDir' -Because 'сообщение о конфликте параметров лога'
        }
        It 'Логирование: при ошибке лог сохраняет команду, вывод и текст ошибки' {
            $outDir = Join-Path $script:TempRoot 'out_logging_error'
            $logPath = Join-Path $script:TempRoot 'logs\error-conversion.log'
            $inputFull = (Get-Item -LiteralPath $multiMkv).FullName
            $envMap = @{
                'GR_TEST_REAL_FFPROBE'          = $script:RealFfprobe
                'GR_TEST_FFPROBE_INPUT_FILE'    = $inputFull
                'GR_TEST_FFPROBE_INPUT_PROFILE' = '8'
                'GR_TEST_FFPROBE_OUTPUT_PROFILE' = '4'
            }
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir, '-LogPath', $logPath
            ) -MockDirs @((Join-Path $script:MockRoot 'ffprobe')) -Environment $envMap
            (($res.ExitCode -ne 0)) | Should -BeTrue -Because 'некорректный результат должен давать ошибку'
            $res.Output | Should -Match 'Проверка выходного файла не пройдена' -Because 'ошибка проверки в консоли'
            $res.Output | Should -Match 'Лог: ' -Because 'путь к логу при ошибке в консоли'

            ((Test-Path -LiteralPath $logPath)) | Should -BeTrue -Because 'лог при ошибке должен сохраняться'
            $logText = Get-Content -LiteralPath $logPath -Raw
            $logText | Should -Match 'Команда: ".*ffmpeg' -Because 'команда ffmpeg в логе ошибки'
            $logText | Should -Match '\| Output #0' -Because 'вывод ffmpeg в логе ошибки'
            $logText | Should -Match 'ОШИБКА: Проверка выходного файла не пройдена' -Because 'текст ошибки в логе'
            $logText | Should -Match 'профиль Dolby Vision 4' -Because 'детали ошибки в логе'
            $logText | Should -Match 'Готово: успешно 0, пропущено 0, ошибок 1' -Because 'итог с ошибкой в логе'
            ((Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) | Should -BeFalse -Because 'некорректный MP4 должен удаляться'
        }
        It 'Режимы -Quiet и -Verbose управляют выводом в консоль' {
            $quietOut = Join-Path $script:TempRoot 'out_quiet'
            $resQuiet = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $quietOut, '-Quiet'
            )
            $resQuiet.ExitCode | Should -Be 0 -Because (('конвертация с -Quiet') + '; вывод:' + "`n" + [string]$resQuiet.Output)
            ((Test-Path -LiteralPath (Join-Path (Join-Path $quietOut $script:TempFolderName) 'multi_dv.mp4'))) | Should -BeTrue -Because 'MP4 при -Quiet не создан'
            (($resQuiet.Output -notmatch 'Этап')) | Should -BeTrue -Because '-Quiet не должен выводить этапы'
            (($resQuiet.Output -notmatch 'Видео:')) | Should -BeTrue -Because '-Quiet не должен выводить сводку по дорожкам'
            (($resQuiet.Output -notmatch 'Проверка: OK')) | Should -BeTrue -Because '-Quiet не должен выводить строку проверки'
            $resQuiet.Output | Should -Match 'Готово: успешно 1, пропущено 0, ошибок 0' -Because 'итоговая сводка при -Quiet'

            $verboseOut = Join-Path $script:TempRoot 'out_verbose'
            $resVerbose = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $verboseOut, '-Verbose'
            )
            $resVerbose.ExitCode | Should -Be 0 -Because (('конвертация с -Verbose') + '; вывод:' + "`n" + [string]$resVerbose.Output)
            $resVerbose.Output | Should -Match 'Параметры запуска:' -Because 'параметры запуска при -Verbose'
            $resVerbose.Output | Should -Match 'Версии инструментов:' -Because 'версии инструментов при -Verbose'
            $resVerbose.Output | Should -Match 'Этап 1/2: Сборка MP4' -Because 'этапы при -Verbose'
            $resVerbose.Output | Should -Match 'Команда: ".*ffmpeg' -Because 'команда ffmpeg при -Verbose'

            $conflictOut = Join-Path $script:TempRoot 'out_quiet_verbose'
            $resConflict = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $conflictOut, '-Quiet', '-Verbose'
            )
            (($resConflict.ExitCode -ne 0)) | Should -BeTrue -Because 'одновременные -Quiet и -Verbose должны давать ошибку'
            $resConflict.Output | Should -Match 'Нельзя одновременно использовать -Quiet и -Verbose' -Because 'сообщение о конфликте режимов'
        }
    }
}
