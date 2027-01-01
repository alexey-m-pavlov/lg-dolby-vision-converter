# Интеграционные тесты конвертера и инспектора на синтетических медиафайлах.
# Запуск: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-SyntheticMedia.ps1

$ErrorActionPreference = 'Stop'

try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch { $null = $_ }

$script:RepoRoot = Split-Path -Parent $PSScriptRoot
$script:ConverterPath = Join-Path (Join-Path $script:RepoRoot 'scripts') 'Convert-DolbyVisionMp4.ps1'
$script:InspectorPath = Join-Path (Join-Path $script:RepoRoot 'scripts') 'Get-DolbyVisionInfo.ps1'
$script:MockRoot = Join-Path $PSScriptRoot 'mocks'
$script:PsExe = (Get-Process -Id $PID).Path

$script:Passed = 0
$script:Failed = 0

function Invoke-External {
    param(
        [string]$Exe,
        [string[]]$Arguments
    )

    $oldPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $Exe @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $oldPreference
    }

    return [pscustomobject]@{
        ExitCode = $code
        Output   = ((@($output) | ForEach-Object { [string]$_ }) -join "`n")
    }
}

function Resolve-RealTool {
    param([string]$Name)

    $cmd = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cmd) {
        throw ("Не найден {0}. Установите FFmpeg и добавьте его в PATH." -f $Name)
    }
    return $cmd.Source
}

$script:RealFfmpeg = Resolve-RealTool 'ffmpeg'
$script:RealFfprobe = Resolve-RealTool 'ffprobe'

$versionCheck = Invoke-External -Exe $script:RealFfmpeg -Arguments @('-version')
if ($versionCheck.ExitCode -ne 0 -or $versionCheck.Output -notmatch 'ffmpeg version (\d+)') {
    throw ("Не удалось определить версию ffmpeg: {0}" -f $versionCheck.Output)
}
if ([int]$Matches[1] -lt 9) {
    throw ("Для интеграционных тестов требуется FFmpeg 9.x, найден ffmpeg {0}.x." -f $Matches[1])
}

function Invoke-ScriptCapture {
    param(
        [string]$ScriptPath,
        [string[]]$Arguments,
        [string[]]$MockDirs = @(),
        [hashtable]$Environment = @{}
    )

    $savedEnvironment = @{}
    foreach ($key in @($Environment.Keys)) {
        $savedEnvironment[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, [string]$Environment[$key], 'Process')
    }

    $savedEncoding = $null
    try {
        $savedEncoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    } catch {
        $savedEncoding = $null
    }

    $mockArgsFile = Join-Path ([IO.Path]::GetTempPath()) ('dovi_mock_args_' + [guid]::NewGuid().ToString('N') + '.txt')
    $savedArgsFile = [Environment]::GetEnvironmentVariable('GR_TEST_MOCK_ARGS_FILE', 'Process')
    [Environment]::SetEnvironmentVariable('GR_TEST_MOCK_ARGS_FILE', $mockArgsFile, 'Process')

    $savedPath = $env:PATH
    $code = -1
    $output = @()
    try {
        if ($MockDirs.Count -gt 0) {
            $resolvedMocks = @()
            foreach ($dir in $MockDirs) {
                $resolvedMocks += (Resolve-Path -LiteralPath $dir).ProviderPath
            }
            $env:PATH = (($resolvedMocks -join ';') + ';' + $savedPath)
        }

        $oldPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $output = & $script:PsExe -NoProfile -ExecutionPolicy Bypass -File $ScriptPath @Arguments 2>&1
            $code = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $oldPreference
        }
    } finally {
        $env:PATH = $savedPath
        [Environment]::SetEnvironmentVariable('GR_TEST_MOCK_ARGS_FILE', $savedArgsFile, 'Process')
        if (Test-Path -LiteralPath $mockArgsFile) {
            Remove-Item -LiteralPath $mockArgsFile -Force -ErrorAction SilentlyContinue
        }
        if ($null -ne $savedEncoding) {
            try { [Console]::OutputEncoding = $savedEncoding } catch { $null = $_ }
        }
        foreach ($key in @($savedEnvironment.Keys)) {
            [Environment]::SetEnvironmentVariable($key, $savedEnvironment[$key], 'Process')
        }
    }

    return [pscustomobject]@{
        ExitCode = $code
        Output   = ((@($output) | ForEach-Object { [string]$_ }) -join "`n")
    }
}

function Invoke-CmdCapture {
    param(
        [string]$BatchPath,
        [string[]]$Arguments = @(),
        [hashtable]$Environment = @{},
        [int]$TimeoutSeconds = 0,
        [switch]$KeepStdinOpen
    )

    # Запуск BAT-обёртки через cmd.exe с перехватом вывода и кода возврата
    $savedEnvironment = @{}
    foreach ($key in @($Environment.Keys)) {
        $savedEnvironment[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, [string]$Environment[$key], 'Process')
    }

    $code = -1
    $output = ''
    $timedOut = $false
    try {
        $argLine = ''
        foreach ($arg in $Arguments) {
            $argLine += ' "' + ([string]$arg).Replace('"', '\"') + '"'
        }
        $commandLine = '/d /s /c ""' + $BatchPath + '"' + $argLine + '"'

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $env:ComSpec
        $psi.Arguments = $commandLine
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true

        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $psi
        [void]$process.Start()
        # Параллельное чтение потоков исключает взаимную блокировку на заполненных каналах
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if (-not $KeepStdinOpen) {
            $process.StandardInput.WriteLine()
            $process.StandardInput.Close()
        }
        if ($TimeoutSeconds -gt 0) {
            $finished = $process.WaitForExit($TimeoutSeconds * 1000)
        } else {
            $process.WaitForExit()
            $finished = $true
        }
        if (-not $finished) {
            $timedOut = $true
            try {
                & taskkill.exe /PID $process.Id /T /F 2>&1 | Out-Null
            } catch {
                try { $process.Kill() } catch { $null = $_ }
            }
            $process.WaitForExit()
        }
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result
        $code = $process.ExitCode
        if ($timedOut) { $code = -1 }
        $process.Dispose()
        $output = $stdout + $stderr
    } finally {
        foreach ($key in @($savedEnvironment.Keys)) {
            [Environment]::SetEnvironmentVariable($key, $savedEnvironment[$key], 'Process')
        }
    }

    return [pscustomobject]@{
        ExitCode = $code
        Output   = $output
        TimedOut = $timedOut
    }
}

function Get-RealProbe {
    param([string]$File)

    $res = Invoke-External -Exe $script:RealFfprobe -Arguments @(
        '-v', 'error', '-print_format', 'json', '-show_streams', '-show_format', '-i', $File
    )
    if ($res.ExitCode -ne 0 -or -not $res.Output) {
        throw ("ffprobe не смог прочитать '{0}': {1}" -f $File, $res.Output)
    }
    return ($res.Output | ConvertFrom-Json)
}

function ConvertFrom-JsonOutput {
    param([string]$Text)

    $raw = $Text | ConvertFrom-Json
    if ($null -eq $raw) { return @() }
    if ($raw -is [System.Array]) { return $raw }
    return @($raw)
}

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

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message)
    if ($Expected -ne $Actual) {
        throw ("{0}: ожидалось '{1}', получено '{2}'" -f $Message, $Expected, $Actual)
    }
}

function Assert-Match {
    param([string]$Text, [string]$Pattern, [string]$Message)
    if ($Text -notmatch $Pattern) {
        throw ("{0}: вывод не соответствует шаблону '{1}': {2}" -f $Message, $Pattern, $Text)
    }
}

function Assert-OutputSuccess {
    param($Result, [string]$Message)
    Assert-Equal 0 $Result.ExitCode ("{0}; вывод:`n{1}" -f $Message, $Result.Output)
}

function Get-DirectorySnapshot {
    param([string]$Root, [string[]]$Exclude = @())

    # Снимок состава файлов и каталогов без учёта времени доступа
    $items = @(Get-ChildItem -LiteralPath $Root -Force -Recurse | Sort-Object FullName)
    $lines = @()
    foreach ($item in $items) {
        $rel = $item.FullName.Substring($Root.Length).TrimStart([char[]]@('\', '/'))
        if ($Exclude -contains $rel) { continue }
        if ($item.PSIsContainer) {
            $lines += ('D:{0}' -f $rel)
        } else {
            $lines += ('F:{0}:{1}' -f $rel, $item.Length)
        }
    }
    return ($lines -join '|')
}

function New-MultiAudioFixture {
    param([string]$Path)

    $ffmpegArgs = @(
        '-hide_banner', '-loglevel', 'error', '-y',
        '-f', 'lavfi', '-i', 'testsrc2=size=160x90:rate=24:duration=1',
        '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000:duration=1',
        '-f', 'lavfi', '-i', 'sine=frequency=660:sample_rate=48000:duration=1',
        '-f', 'lavfi', '-i', 'sine=frequency=880:sample_rate=48000:duration=1',
        '-map', '0:v', '-map', '1:a', '-map', '2:a', '-map', '3:a',
        '-c:v', 'libx265', '-preset', 'ultrafast', '-x265-params', 'log-level=error', '-pix_fmt', 'yuv420p',
        '-c:a:0', 'aac', '-ac:a:0', '2', '-b:a:0', '96k',
        '-c:a:1', 'ac3', '-ac:a:1', '6', '-b:a:1', '384k',
        '-c:a:2', 'flac', '-ac:a:2', '2',
        '-metadata:s:a:0', 'language=eng',
        '-metadata:s:a:0', 'title=English AAC',
        '-metadata:s:a:1', 'language=rus',
        '-metadata:s:a:1', 'title=Russian AC3',
        '-metadata:s:a:2', 'language=jpn',
        '-metadata:s:a:2', 'title=Japanese FLAC',
        $Path
    )
    $res = Invoke-External -Exe $script:RealFfmpeg -Arguments $ffmpegArgs
    if ($res.ExitCode -ne 0) {
        throw ("Не удалось создать синтетический MKV с аудиодорожками: {0}" -f $res.Output)
    }
}

function New-SubtitleFixture {
    param([string]$Path)

    $srtPath = $Path + '.srt'
    $srt = @(
        '1',
        '00:00:00,000 --> 00:00:01,000',
        'Hello synthetic subtitles',
        ''
    ) -join "`r`n"
    Set-Content -LiteralPath $srtPath -Value $srt -Encoding Ascii

    try {
        $ffmpegArgs = @(
            '-hide_banner', '-loglevel', 'error', '-y',
            '-f', 'lavfi', '-i', 'testsrc2=size=160x90:rate=24:duration=1',
            '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000:duration=1',
            '-i', $srtPath,
            '-map', '0:v', '-map', '1:a', '-map', '2:s',
            '-c:v', 'libx265', '-preset', 'ultrafast', '-x265-params', 'log-level=error', '-pix_fmt', 'yuv420p',
            '-c:a', 'aac', '-ac', '2', '-b:a', '96k',
            '-c:s', 'srt',
            '-metadata:s:s:0', 'language=rus',
            '-metadata:s:s:0', 'title=Russian subtitles',
            $Path
        )
        $res = Invoke-External -Exe $script:RealFfmpeg -Arguments $ffmpegArgs
        if ($res.ExitCode -ne 0) {
            throw ("Не удалось создать синтетический MKV с субтитрами: {0}" -f $res.Output)
        }
    } finally {
        Remove-Item -LiteralPath $srtPath -Force -ErrorAction SilentlyContinue
    }
}

$script:TempRoot = Join-Path ([IO.Path]::GetTempPath()) ('dovi_media_tests_' + [guid]::NewGuid().ToString('N'))
$script:TempFolderName = Split-Path -Leaf $script:TempRoot
New-Item -ItemType Directory -Path $script:TempRoot -Force | Out-Null

$exitCode = 0
try {
    $multiMkv = Join-Path $script:TempRoot 'multi.mkv'
    $subtitleMkv = Join-Path $script:TempRoot 'subtitles.mkv'
    New-MultiAudioFixture -Path $multiMkv
    New-SubtitleFixture -Path $subtitleMkv

    Test-Case 'ffmpeg lavfi создаёт синтетические MKV с нужными дорожками' {
        Assert-True (Test-Path -LiteralPath $multiMkv) 'нет multi.mkv'
        Assert-True (Test-Path -LiteralPath $subtitleMkv) 'нет subtitles.mkv'

        $multiProbe = Get-RealProbe -File $multiMkv
        $multiVideo = @($multiProbe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
        $multiAudio = @($multiProbe.streams | Where-Object { $_.codec_type -eq 'audio' })
        Assert-Equal 'hevc' $multiVideo.codec_name 'видеокодек multi.mkv'
        Assert-Equal 3 $multiAudio.Count 'число аудиодорожек multi.mkv'
        Assert-Equal 'aac,ac3,flac' (($multiAudio | ForEach-Object { $_.codec_name }) -join ',') 'кодеки аудио multi.mkv'

        $subProbe = Get-RealProbe -File $subtitleMkv
        $subs = @($subProbe.streams | Where-Object { $_.codec_type -eq 'subtitle' })
        Assert-Equal 1 $subs.Count 'число субтитров subtitles.mkv'
        Assert-Equal 'subrip' $subs[0].codec_name 'кодек субтитров subtitles.mkv'
    }

    Test-Case 'MKV с несколькими аудиодорожками: совместимые копируются, FLAC → E-AC3' {
        $outDir = Join-Path $script:TempRoot 'out_multi'
        $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $outDir
        )
        Assert-OutputSuccess $res 'конвертация multi.mkv'

        $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
        Assert-True (Test-Path -LiteralPath $outFile) 'выходной MP4 не создан'

        $probe = Get-RealProbe -File $outFile
        $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
        $audios = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' })
        Assert-Equal 'hevc' $video.codec_name 'видеокодек результата'
        Assert-Equal 'hvc1' $video.codec_tag_string 'тег HEVC без DV'
        Assert-Equal 3 $audios.Count 'число аудиодорожек результата'
        Assert-Equal 'aac' $audios[0].codec_name 'AAC скопирован'
        Assert-Equal 'ac3' $audios[1].codec_name 'AC3 скопирован'
        Assert-Equal 'eac3' $audios[2].codec_name 'FLAC перекодирован в E-AC3'
        Assert-Equal 2 ([int]$audios[2].channels) 'каналы E-AC3'
        Assert-Match $res.Output 'Проверка: OK' 'строка пост-проверки'
    }

    Test-Case '-AudioBitrate применяется к E-AC3, AC3 и AAC' {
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
            Assert-OutputSuccess $res ("DryRun с -Audio {0}" -f $case.Audio)
            $codec = $case.Audio.ToLower()
            Assert-Match $res.Output ("-c:a:0\s+{0}\b" -f [regex]::Escape($codec)) ("кодек {0} в команде" -f $case.Audio)
            Assert-Match $res.Output ("-b:a:0\s+{0}k\b" -f $case.Bitrate) ("битрейт {0} для {1}" -f $case.Bitrate, $case.Audio)
            Assert-True (-not (Test-Path -LiteralPath $outDir)) 'DryRun не должен создавать OutDir'
        }
    }

    Test-Case '-AudioBitrate вне диапазона и превышение лимита AC3 дают понятные ошибки' {
        foreach ($bad in @('0', '-64', '1537')) {
            $outDir = Join-Path $script:TempRoot ('out_bad_bitrate_' + ($bad -replace '-', 'neg'))
            $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
                '-Path', $multiMkv, '-OutDir', $outDir, '-AudioBitrate', $bad, '-DryRun'
            )
            Assert-True ($res.ExitCode -ne 0) ("битрейт {0} должен отклоняться" -f $bad)
            Assert-Match $res.Output 'Audio\s+Bitrate' ("ошибка упоминает параметр для {0}" -f $bad)
            Assert-True (-not (Test-Path -LiteralPath $outDir)) 'неверный битрейт не должен создавать OutDir'
        }

        $outDirAc3 = Join-Path $script:TempRoot 'out_bad_ac3_bitrate'
        $resAc3 = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $outDirAc3, '-Audio', 'Ac3', '-AudioBitrate', '768', '-DryRun'
        )
        Assert-True ($resAc3.ExitCode -ne 0) 'AC3 с битрейтом 768 кбит/с должен отклоняться'
        Assert-Match $resAc3.Output '768.*AC3.*640' 'понятная ошибка о лимите AC3'
        Assert-True (-not (Test-Path -LiteralPath $outDirAc3)) 'ошибка AC3 не должна создавать OutDir'
    }

    Test-Case 'MKV с текстовыми субтитрами: subrip → mov_text с языком и названием' {
        $outDir = Join-Path $script:TempRoot 'out_subtitles'
        $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $subtitleMkv, '-OutDir', $outDir
        )
        Assert-OutputSuccess $res 'конвертация subtitles.mkv'

        $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'subtitles_dv.mp4'
        Assert-True (Test-Path -LiteralPath $outFile) 'выходной MP4 с субтитрами не создан'

        $probe = Get-RealProbe -File $outFile
        $subs = @($probe.streams | Where-Object { $_.codec_type -eq 'subtitle' })
        Assert-Equal 1 $subs.Count 'число субтитров результата'
        Assert-Equal 'mov_text' $subs[0].codec_name 'кодек субтитров результата'
        Assert-Equal 'rus' $subs[0].tags.language 'язык субтитров'

        $title = ''
        if ($subs[0].tags) {
            if ($subs[0].tags.title) { $title = [string]$subs[0].tags.title }
            elseif ($subs[0].tags.handler_name) { $title = [string]$subs[0].tags.handler_name }
        }
        Assert-Equal 'Russian subtitles' $title 'название субтитров'
    }

    Test-Case 'Инспектор в JSON: файл без DV, аудио и субтитры' {
        $res = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
            '-Path', $multiMkv, '-Json', '-NoDoviTool'
        )
        Assert-OutputSuccess $res 'инспектор multi.mkv -Json'
        $parsed = @(ConvertFrom-JsonOutput $res.Output)
        Assert-Equal 1 $parsed.Count 'число записей JSON'
        $info = $parsed[0]
        Assert-True (-not [bool]$info.DolbyVision.HasDv) 'DV не должен обнаруживаться'
        Assert-Equal 'disabled' ([string]$info.DolbyVision.DetectionStatus) 'статус проверки при -NoDoviTool'
        Assert-True ([bool]$info.DolbyVision.CheckIncomplete) 'проверка с -NoDoviTool неполная'
        Assert-Match ([string]$info.LgVerdict) 'не проверен' 'вердикт при отключённой проверке'
        Assert-True ([string]$info.LgVerdict -notmatch 'без Dolby Vision') 'вердикт не должен утверждать отсутствие DV'
        Assert-Match ((@($info.Warnings) -join '; ')) 'не проверено' 'предупреждение о неполной проверке'
        Assert-Equal 'hevc' ([string]$info.Video.Codec) 'видеокодек в JSON'
        $infoAudios = @($info.Audios)
        Assert-Equal 3 $infoAudios.Count 'число аудио в JSON'
        Assert-Equal 'aac,ac3,flac' (($infoAudios | ForEach-Object { $_.Codec }) -join ',') 'кодеки аудио в JSON'
        Assert-True (-not [bool]$infoAudios[2].Compatible) 'FLAC помечен несовместимым'
        Assert-True ([bool]$info.HasIncompatibleAudio) 'флаг несовместимого аудио'
        $infoSubtitles = @($info.Subtitles)
        Assert-Equal 0 $infoSubtitles.Count 'субтитров в JSON нет'

        $subRes = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
            '-Path', $subtitleMkv, '-Json', '-NoDoviTool'
        )
        Assert-OutputSuccess $subRes 'инспектор subtitles.mkv -Json'
        $subParsed = @(ConvertFrom-JsonOutput $subRes.Output)
        Assert-Equal 1 $subParsed.Count 'число записей JSON для субтитров'
        $subInfo = $subParsed[0]
        $subTracks = @($subInfo.Subtitles)
        Assert-Equal 1 $subTracks.Count 'число субтитров в JSON'
        Assert-Equal 'subrip' ([string]$subTracks[0].Codec) 'кодек субтитров в JSON'
        Assert-True ([bool]$subTracks[0].Compatible) 'SRT совместим с MP4'
        Assert-Match ([string]$subTracks[0].Mp4Action) 'mov_text' 'действие для SRT'
    }

    Test-Case '-DryRun печатает команды и не создаёт выходной файл' {
        $outDir = Join-Path $script:TempRoot 'out_dryrun'
        $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $outDir, '-DryRun'
        )
        Assert-OutputSuccess $res 'DryRun multi.mkv'
        Assert-Match $res.Output 'ffmpeg' 'в выводе должна быть команда ffmpeg'
        Assert-Match $res.Output '\-c:v\s+copy' 'в команде должно быть копирование видео'
        Assert-Match $res.Output 'multi_dv\..*\.tmp\.mp4' 'в команде должен быть временный выходной файл'
        Assert-True (-not (Test-Path -LiteralPath $outDir)) 'DryRun не должен создавать OutDir'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) 'DryRun не должен создавать MP4'
    }

    Test-Case '-DryRun не меняет файловую систему, кроме явно запрошенного лога' {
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
        Assert-OutputSuccess $res 'DryRun без побочных эффектов'
        Assert-Equal $before (Get-DirectorySnapshot $workDir) 'DryRun не должен менять содержимое рабочей папки'
        Assert-True (-not (Test-Path -LiteralPath $outDir)) 'DryRun не должен создавать OutDir'
        Assert-True (-not (Test-Path -LiteralPath $tempDir)) 'DryRun не должен создавать TempDir'
        Assert-True (Test-Path -LiteralPath $orphanDir) 'DryRun не должен удалять осиротевшие .dovi_tmp_*'

        $logPath = Join-Path $workDir 'dryrun.log'
        $resLog = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $inputCopy, '-OutDir', $outDir, '-DryRun', '-LogPath', $logPath
        )
        Assert-OutputSuccess $resLog 'DryRun с явным логом'
        Assert-True (Test-Path -LiteralPath $logPath) 'Явно указанный -LogPath должен создавать лог'
        Assert-Equal $before (Get-DirectorySnapshot $workDir -Exclude @('dryrun.log')) 'DryRun с логом не должен менять остальные файлы'
    }

    Test-Case '-DryRun для Profile 7 не создаёт каталоги и не удаляет осиротевшие' {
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
        Assert-OutputSuccess $res 'DryRun Profile 7'
        Assert-Match $res.Output 'dovi_tool' 'в выводе должна быть команда dovi_tool'
        Assert-Equal $before (Get-DirectorySnapshot $workDir) 'DryRun Profile 7 не должен менять рабочую папку'
        Assert-True (-not (Test-Path -LiteralPath $outDir)) 'DryRun Profile 7 не должен создавать OutDir'
        Assert-True (-not (Test-Path -LiteralPath $tempDir)) 'DryRun Profile 7 не должен создавать TempDir'
        Assert-True (Test-Path -LiteralPath $orphanDir) 'DryRun Profile 7 не должен удалять осиротевшие .dovi_tmp_*'
    }

    Test-Case '-AudioTracks выбирает указанные аудиодорожки' {
        $probe = Get-RealProbe -File $multiMkv
        $audios = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' })
        $idFirst = [int]$audios[0].index
        $idThird = [int]$audios[2].index

        $outDir = Join-Path $script:TempRoot 'out_tracks'
        $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $outDir, '-AudioTracks', ("{0},{1}" -f $idFirst, $idThird)
        )
        Assert-OutputSuccess $res 'конвертация с -AudioTracks'

        $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
        Assert-True (Test-Path -LiteralPath $outFile) 'выходной MP4 с выбранными дорожками не создан'
        $outProbe = Get-RealProbe -File $outFile
        $outAudios = @($outProbe.streams | Where-Object { $_.codec_type -eq 'audio' })
        Assert-Equal 2 $outAudios.Count 'число выбранных аудиодорожек'
        Assert-Equal 'aac,eac3' (($outAudios | ForEach-Object { $_.codec_name }) -join ',') 'кодеки выбранных дорожек'
    }

    Test-Case 'Неверные ID аудио и субтитров дают понятные ошибки' {
        $outDirMissingAudio = Join-Path $script:TempRoot 'out_bad_audio_id'
        $resAudio = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $outDirMissingAudio, '-AudioTracks', '999'
        )
        Assert-True ($resAudio.ExitCode -ne 0) 'отсутствующий ID аудио должен давать ошибку'
        Assert-Match $resAudio.Output 'Аудиодорожка с ID 999 не найдена' 'ошибка отсутствующего аудио'
        Assert-Match $resAudio.Output 'Доступные ID' 'список доступных ID аудио'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $outDirMissingAudio $script:TempFolderName) 'multi_dv.mp4'))) 'MP4 не должен создаваться'

        $outDirBadAudio = Join-Path $script:TempRoot 'out_bad_audio_token'
        $resBadAudio = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $outDirBadAudio, '-AudioTracks', 'abc'
        )
        Assert-True ($resBadAudio.ExitCode -ne 0) 'некорректный ID аудио должен давать ошибку'
        Assert-Match $resBadAudio.Output 'Некорректный ID аудиодорожки: abc' 'ошибка формата аудио ID'

        $outDirMissingSub = Join-Path $script:TempRoot 'out_bad_sub_id'
        $resSub = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $subtitleMkv, '-OutDir', $outDirMissingSub, '-SubtitleTracks', '999'
        )
        Assert-True ($resSub.ExitCode -ne 0) 'отсутствующий ID субтитра должен давать ошибку'
        Assert-Match $resSub.Output 'Субтитр с ID 999 не найден' 'ошибка отсутствующего субтитра'

        $outDirBadSub = Join-Path $script:TempRoot 'out_bad_sub_token'
        $resBadSub = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $subtitleMkv, '-OutDir', $outDirBadSub, '-SubtitleTracks', 'abc'
        )
        Assert-True ($resBadSub.ExitCode -ne 0) 'некорректный ID субтитра должен давать ошибку'
        Assert-Match $resBadSub.Output 'Некорректный ID субтитра: abc' 'ошибка формата ID субтитра'
    }

    Test-Case 'Ошибки чтения: повреждённый файл и отсутствующий путь' {
        $brokenFile = Join-Path $script:TempRoot 'broken.mkv'
        Set-Content -LiteralPath $brokenFile -Value 'this is not a media file' -Encoding Ascii

        $outDir = Join-Path $script:TempRoot 'out_broken'
        $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $brokenFile, '-OutDir', $outDir
        )
        Assert-True ($res.ExitCode -ne 0) 'повреждённый файл должен давать ошибку'
        Assert-Match $res.Output 'ffprobe не смог прочитать файл' 'сообщение об ошибке чтения'
        Assert-Match $res.Output 'ОШИБКА:' 'строка ошибки в выводе конвертера'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'broken_dv.mp4'))) 'MP4 для повреждённого файла не создаётся'

        $resInspector = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
            '-Path', $brokenFile, '-Json', '-NoDoviTool'
        )
        Assert-True ($resInspector.ExitCode -ne 0) 'инспектор должен вернуть ошибку для повреждённого файла'
        $brokenParsed = @(ConvertFrom-JsonOutput $resInspector.Output)
        Assert-Equal 1 $brokenParsed.Count 'одна запись об ошибке в JSON'
        Assert-True ($null -ne $brokenParsed[0].PSObject.Properties['Error']) 'в JSON должна быть ошибка'
        Assert-Match ([string]$brokenParsed[0].Error) 'ffprobe не смог прочитать файл' 'ошибка чтения в JSON'

        $missingFile = Join-Path $script:TempRoot 'missing file.mkv'
        $resMissing = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
            '-Path', $missingFile, '-Json', '-NoDoviTool'
        )
        Assert-True ($resMissing.ExitCode -ne 0) 'инспектор должен вернуть ошибку для отсутствующего пути'
        $missingParsed = @(ConvertFrom-JsonOutput $resMissing.Output)
        Assert-Equal 1 $missingParsed.Count 'одна запись об отсутствующем пути'
        Assert-True ($null -ne $missingParsed[0].PSObject.Properties['Error']) 'в JSON должна быть ошибка пути'
    }

    Test-Case 'Пути с пробелами и кириллицей в конвертере и инспекторе' {
        $mediaDir = Join-Path $script:TempRoot 'Медиа с пробелами'
        New-Item -ItemType Directory -Path $mediaDir -Force | Out-Null
        $cyrInput = Join-Path $mediaDir 'Фильм с пробелами.mkv'
        Copy-Item -LiteralPath $multiMkv -Destination $cyrInput

        $outDir = Join-Path $script:TempRoot 'Результат с пробелами'
        $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $cyrInput, '-OutDir', $outDir
        )
        Assert-OutputSuccess $res 'конвертация файла с кириллицей и пробелами'

        $outFile = Join-Path (Join-Path $outDir 'Медиа с пробелами') 'Фильм с пробелами_dv.mp4'
        Assert-True (Test-Path -LiteralPath $outFile) 'выходной MP4 с кириллическим именем не создан'
        $outProbe = Get-RealProbe -File $outFile
        $outAudioCount = @($outProbe.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
        Assert-Equal 3 $outAudioCount 'аудиодорожки в результате'

        $inspectorRes = Invoke-ScriptCapture -ScriptPath $script:InspectorPath -Arguments @(
            '-Path', $cyrInput, '-Json', '-NoDoviTool'
        )
        Assert-OutputSuccess $inspectorRes 'инспектор файла с кириллицей и пробелами'
        $parsed = @(ConvertFrom-JsonOutput $inspectorRes.Output)
        Assert-Equal 1 $parsed.Count 'одна запись JSON для файла с кириллицей'
        Assert-Equal 'hevc' ([string]$parsed[0].Video.Codec) 'видеокодек файла с кириллицей'
        $cyrAudios = @($parsed[0].Audios)
        Assert-Equal 3 $cyrAudios.Count 'аудиодорожки в JSON для файла с кириллицей'
    }

    Test-Case 'DV Profile 8: remux в MP4 с тегом dvh1 (мок ffprobe)' {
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
        Assert-OutputSuccess $res 'конвертация Profile 8 с моком ffprobe'
        Assert-Match $res.Output 'DOVI profile 8' 'пост-проверка должна видеть Profile 8'

        $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
        Assert-True (Test-Path -LiteralPath $outFile) 'выходной MP4 для Profile 8 не создан'
        $probe = Get-RealProbe -File $outFile
        $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
        Assert-Equal 'hevc' $video.codec_name 'видеокодек результата Profile 8'
        Assert-Equal 'dvh1' $video.codec_tag_string 'тег DV в MP4'
        $p8AudioCount = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
        Assert-Equal 3 $p8AudioCount 'аудиодорожки результата Profile 8'
    }

    Test-Case 'DV только по RPU без DOVI config: remux добавляет dovi_rpu и DOVI configuration record' {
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
        Assert-OutputSuccess $res 'remux DV, найденного только по RPU'
        Assert-Match $res.Output 'Проверка: OK.*DOVI profile 8' 'пост-проверка видит DOVI configuration record'
        Assert-Match $res.Output 'DV: Profile 8' 'сводка содержит профиль из RPU'

        $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
        Assert-True (Test-Path -LiteralPath $outFile) 'выходной MP4 для RPU-only DV не создан'
        $probe = Get-RealProbe -File $outFile
        $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
        Assert-Equal 'dvh1' $video.codec_tag_string 'тег DV в MP4 для RPU-only DV'

        Assert-True (Test-Path -LiteralPath $ffmpegLog) 'ffmpeg не вызывался'
        $ffmpegText = Get-Content -LiteralPath $ffmpegLog -Raw
        Assert-Match $ffmpegText 'dovi_rpu=compression=none' 'BSF dovi_rpu для DV без контейнерной записи'
        Assert-Match $ffmpegText '\-strict unofficial' 'флаг -strict unofficial для RPU-only DV'
        Assert-Match $ffmpegText '\-tag:v dvh1' 'тег dvh1 для RPU-only DV'
    }

    Test-Case 'Неполное определение DV: предупреждение и обработка как обычный HEVC без ложного «нет DV»' {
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
        Assert-OutputSuccess $res 'обработка при ошибке определения DV'
        Assert-Match $res.Output 'Наличие Dolby Vision не определено' 'предупреждение о неполной проверке'
        Assert-Match $res.Output 'DV: не проверено \(error\)' 'сводка не утверждает отсутствие DV'

        $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
        Assert-True (Test-Path -LiteralPath $outFile) 'выходной MP4 при неполной проверке не создан'
        $probe = Get-RealProbe -File $outFile
        $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
        Assert-Equal 'hvc1' $video.codec_tag_string 'тег hvc1 при обработке как обычный HEVC'
    }

    Test-Case 'DV Profile вне 5/7/8: Auto завершается ошибкой без создания MP4' {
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
        Assert-True ($res.ExitCode -ne 0) 'Profile 4 должен давать ошибку'
        Assert-Match $res.Output 'Profile 4 не поддерживается LG' 'ошибка содержит профиль'
        Assert-Match $res.Output 'Profile 5 и 8\.x' 'ошибка перечисляет поддерживаемые профили'
        Assert-Match $res.Output 'Рекомендация' 'ошибка содержит рекомендацию'
        Assert-True ($res.Output -notmatch 'Проверка: OK') 'неподдерживаемый профиль не должен получать OK'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) 'MP4 для Profile 4 не создаётся'
    }

    Test-Case 'Пост-проверка отклоняет неподдерживаемый профиль DV в результате' {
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
        Assert-True ($res.ExitCode -ne 0) 'неподдерживаемый профиль в результате должен давать ошибку'
        Assert-Match $res.Output 'Проверка выходного файла не пройдена' 'сообщение о провале пост-проверки'
        Assert-Match $res.Output 'профиль Dolby Vision 4 не поддерживается LG' 'пост-проверка называет профиль'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) 'некорректный MP4 должен удаляться'
        $leftover = @(Get-ChildItem -LiteralPath $outDir -Force -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like '*.tmp.mp4' })
        Assert-Equal 0 $leftover.Count 'временный MP4 должен удаляться после провала проверки'
    }

    Test-Case 'Ошибка ffmpeg не оставляет временных файлов и сохраняет прежний результат с -Force' {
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
        Assert-True ($res.ExitCode -ne 0) 'сбой ffmpeg должен давать ошибку'
        Assert-Equal 'sentinel' ((Get-Content -LiteralPath $existingOut -Raw).Trim()) 'прежний MP4 должен сохраняться при сбое ffmpeg'
        $leftover = @(Get-ChildItem -LiteralPath $outDir -Force -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like '*.tmp.mp4' })
        Assert-Equal 0 $leftover.Count 'временный MP4 должен удаляться после сбоя ffmpeg'
    }

    Test-Case 'Провал пост-проверки с -Force сохраняет прежний результат и не оставляет временных файлов' {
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
        Assert-True ($res.ExitCode -ne 0) 'некорректный результат должен давать ошибку'
        Assert-Equal 'sentinel' ((Get-Content -LiteralPath $existingOut -Raw).Trim()) 'прежний MP4 должен сохраняться при провале проверки'
        $leftover = @(Get-ChildItem -LiteralPath $outDir -Force -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like '*.tmp.mp4' })
        Assert-Equal 0 $leftover.Count 'временный MP4 должен удаляться после провала проверки'
    }

    Test-Case 'DV Profile 7 + -Mode Remux: ошибка до обработки без создания файлов и каталогов' {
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
            Assert-True ($res.ExitCode -ne 0) ("Profile 7 в режиме Remux ({0}) должен давать ошибку" -f $variant.Name)
            Assert-Match $res.Output 'Profile 7' ("ошибка должна называть профиль ({0})" -f $variant.Name)
            Assert-Match $res.Output 'Auto' ("ошибка должна предлагать Auto ({0})" -f $variant.Name)
            Assert-Match $res.Output 'P7ToP81' ("ошибка должна предлагать P7ToP81 ({0})" -f $variant.Name)
            Assert-True ($res.Output -notmatch 'Предупреждение: Profile 7') ("не должно быть предупреждения о remux Profile 7 ({0})" -f $variant.Name)
            Assert-True (-not (Test-Path -LiteralPath $outDir)) ("OutDir не должен создаваться ({0})" -f $variant.Name)
            Assert-True (-not (Test-Path -LiteralPath $tempDir)) ("TempDir не должен создаваться ({0})" -f $variant.Name)
            Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) ("выходной MP4 не должен создаваться ({0})" -f $variant.Name)
        }
    }

    Test-Case 'P7ToP81 без dovi_tool: ошибка до создания каталогов и извлечения HEVC' {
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
        Assert-True ($res.ExitCode -ne 0) 'P7ToP81 без dovi_tool должен давать ошибку'
        Assert-Match $res.Output 'dovi_tool' 'ошибка должна упоминать dovi_tool'
        Assert-Match $res.Output 'Profile 7' 'ошибка должна упоминать Profile 7'
        Assert-True (-not (Test-Path -LiteralPath $outDir)) 'OutDir не должен создаваться'
        Assert-True (-not (Test-Path -LiteralPath $tempDir)) 'TempDir не должен создаваться'
        if (Test-Path -LiteralPath $ffmpegLog) {
            $logText = Get-Content -LiteralPath $ffmpegLog -Raw
            Assert-True ($logText -notmatch 'source\.hevc') 'извлечение HEVC не должно запускаться'
            Assert-True ($logText -notmatch '\.dovi_tmp_') 'временный каталог не должен создаваться'
        }
    }

    Test-Case 'P7ToP81 с Profile 5/8: ошибка без создания каталогов' {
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
            Assert-True ($res.ExitCode -ne 0) ("P7ToP81 с Profile {0} должен давать ошибку" -f $dvProfile)
            Assert-Match $res.Output 'P7ToP81 требует Dolby Vision Profile 7' ("сообщение о неверном профиле ({0})" -f $dvProfile)
            Assert-Match $res.Output ("Profile {0}" -f $dvProfile) ("ошибка называет обнаруженный профиль ({0})" -f $dvProfile)
            Assert-True (-not (Test-Path -LiteralPath $outDir)) ("OutDir не должен создаваться (Profile {0})" -f $dvProfile)
            Assert-True (-not (Test-Path -LiteralPath $tempDir)) ("TempDir не должен создаваться (Profile {0})" -f $dvProfile)
        }
    }

    Test-Case 'Существующий выходной файл не скрывает несовместимость режима с профилем' {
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
            Assert-True ($res.ExitCode -ne 0) ("несовместимый режим с Profile {0} должен давать ошибку" -f $dvProfile)
            Assert-Match $res.Output 'P7ToP81 требует Dolby Vision Profile 7' ("ошибка режима при существующем файле ({0})" -f $dvProfile)
            Assert-True ($res.Output -notmatch 'Пропуск \(уже есть\)') ("не должно быть пропуска существующего файла ({0})" -f $dvProfile)
            Assert-Equal 'sentinel' ((Get-Content -LiteralPath $existingOut -Raw).Trim()) ("существующий файл не должен меняться ({0})" -f $dvProfile)
        }
    }

    Test-Case 'DV Profile 7: dovi_tool, dovi_rpu bsf и очистка временных файлов' {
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
        Assert-OutputSuccess $res 'конвертация Profile 7 с моками'
        Assert-Match $res.Output 'DOVI profile 8' 'пост-проверка должна видеть Profile 8'
        Assert-Match $res.Output 'Этап 1/4: Извлечение HEVC' 'этап извлечения HEVC'
        Assert-Match $res.Output 'Этап 2/4: dovi_tool: Profile 7 -> Profile 8\.1' 'этап dovi_tool'
        Assert-Match $res.Output 'Этап 3/4: Сборка MP4' 'этап сборки MP4'
        Assert-Match $res.Output 'Этап 4/4: Проверка результата' 'этап проверки результата'

        $outFile = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
        Assert-True (Test-Path -LiteralPath $outFile) 'выходной MP4 для Profile 7 не создан'
        $probe = Get-RealProbe -File $outFile
        $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
        Assert-Equal 'hevc' $video.codec_name 'видеокодек результата Profile 7'
        Assert-Equal 'dvh1' $video.codec_tag_string 'тег DV в MP4 после Profile 7'
        $p7AudioCount = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
        Assert-Equal 3 $p7AudioCount 'аудиодорожки результата Profile 7'

        Assert-True (Test-Path -LiteralPath $doviLog) 'dovi_tool не вызывался'
        $doviText = Get-Content -LiteralPath $doviLog -Raw
        Assert-Match $doviText '\-m 2 convert --discard' 'аргументы dovi_tool для P7 → P8.1'
        Assert-Match $doviText 'source\.hevc' 'входной HEVC для dovi_tool'
        Assert-Match $doviText 'p81\.hevc' 'выходной HEVC для dovi_tool'

        Assert-True (Test-Path -LiteralPath $ffmpegLog) 'ffmpeg не вызывался'
        $ffmpegText = Get-Content -LiteralPath $ffmpegLog -Raw
        Assert-Match $ffmpegText 'dovi_rpu=compression=none' 'BSF dovi_rpu при сборке MP4'
        Assert-Match $ffmpegText '\-strict unofficial' 'флаг -strict unofficial'
        Assert-Match $ffmpegText '\-tag:v dvh1' 'тег dvh1 при сборке MP4'

        $leftoverTemp = @(Get-ChildItem -LiteralPath $outDir -Force -Recurse -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like '.dovi_tmp_*' })
        Assert-Equal 0 $leftoverTemp.Count 'временные каталоги .dovi_tmp_* должны удаляться'
        $leftoverHevc = @(Get-ChildItem -LiteralPath $outDir -Force -Recurse -Filter '*.hevc' -ErrorAction SilentlyContinue)
        Assert-Equal 0 $leftoverHevc.Count 'временные HEVC-файлы должны удаляться'
    }

    Test-Case 'Конвертер: несколько файлов и папка с -Recurse' {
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
        Assert-OutputSuccess $resMulti 'конвертация нескольких файлов'
        Assert-True (Test-Path -LiteralPath (Join-Path (Join-Path $outMulti 'Мультифайлы с пробелами') 'Первый файл_dv.mp4')) 'нет результата для первого файла'
        Assert-True (Test-Path -LiteralPath (Join-Path (Join-Path $outMulti 'Вложенная папка') 'Второй файл_dv.mp4')) 'нет результата для второго файла'

        $outFolder = Join-Path $script:TempRoot 'Результат папки'
        $resFolder = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            $multiDir, '-OutDir', $outFolder, '-Recurse', '-Audio', 'Copy'
        )
        Assert-OutputSuccess $resFolder 'рекурсивная конвертация папки'
        Assert-True (Test-Path -LiteralPath (Join-Path (Join-Path $outFolder 'Мультифайлы с пробелами') 'Первый файл_dv.mp4')) 'нет результата верхнего уровня'
        Assert-True (Test-Path -LiteralPath (Join-Path (Join-Path $outFolder 'Мультифайлы с пробелами') 'Вложенная папка\Второй файл_dv.mp4')) 'нет вложенного результата'
    }

    Test-Case 'Конвертер: одинаковые имена из разных папок разводятся по папкам-источникам' {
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
        Assert-OutputSuccess $res 'конвертация одинаковых имён из разных папок'
        $outA = Join-Path (Join-Path $outDir 'Источник A') 'movie_dv.mp4'
        $outB = Join-Path (Join-Path $outDir 'Источник B') 'movie_dv.mp4'
        Assert-True (Test-Path -LiteralPath $outA) 'нет результата из папки A'
        Assert-True (Test-Path -LiteralPath $outB) 'нет результата из папки B'
        Assert-Match $res.Output 'Готово: успешно 2, пропущено 0, ошибок 0' 'сводка без пропусков и ошибок'
    }

    Test-Case 'Конвертер: оставшиеся коллизии путей дают ошибку до обработки' {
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
        Assert-True ($res.ExitCode -ne 0) 'коллизия путей должна давать ошибку'
        Assert-Match $res.Output 'Конфликт итоговых путей' 'понятное сообщение о коллизии'
        Assert-Match $res.Output 'Готово: успешно 0, пропущено 0, ошибок 2' 'коллизии учитываются как ошибки'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $outDir 'Same') 'movie_dv.mp4'))) 'при коллизии MP4 не создаётся'
    }

    Test-Case 'Конвертер: пропуск существующего результата учитывается в сводке' {
        $outDir = Join-Path $script:TempRoot 'out_skip_summary'
        $first = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $outDir, '-Audio', 'Copy'
        )
        Assert-OutputSuccess $first 'первая конвертация для проверки пропуска'
        $expectedOut = Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'
        Assert-True (Test-Path -LiteralPath $expectedOut) 'нет результата первой конвертации'

        $second = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $outDir, '-Audio', 'Copy'
        )
        Assert-OutputSuccess $second 'повторный запуск без -Force'
        Assert-Match $second.Output 'Пропуск \(уже есть\)' 'сообщение о пропуске существующего файла'
        Assert-Match $second.Output 'Готово: успешно 0, пропущено 1, ошибок 0' 'пропуск учитывается отдельно от успеха'
        Assert-True ($second.Output -notmatch 'Файл обработан успешно') 'пропущенный файл не должен считаться успешным'
    }

    Test-Case 'Convert-DV.bat через cmd.exe: файлы, папка, параметры и отсутствие -Force по умолчанию' {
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
        Assert-OutputSuccess $resFiles 'Convert-DV.bat с несколькими файлами'
        $firstOut = Join-Path (Join-Path $batOut 'BAT тест') 'First file_dv.mp4'
        $secondOut = Join-Path (Join-Path $batOut 'Подпапка') 'Второй файл_dv.mp4'
        Assert-True (Test-Path -LiteralPath $firstOut) 'BAT не создал результат для первого файла'
        Assert-True (Test-Path -LiteralPath $secondOut) 'BAT не создал результат для второго файла'

        $batFolderOut = Join-Path $script:TempRoot 'BAT folder out'
        $resFolder = Invoke-CmdCapture -BatchPath $convertBat -Arguments @(
            $batDir, '-OutDir', $batFolderOut, '-Audio', 'Copy'
        )
        Assert-OutputSuccess $resFolder 'Convert-DV.bat с папкой'
        Assert-True (Test-Path -LiteralPath (Join-Path (Join-Path $batFolderOut 'BAT тест') 'First file_dv.mp4')) 'BAT не обработал файл верхнего уровня'
        Assert-True (Test-Path -LiteralPath (Join-Path (Join-Path $batFolderOut 'BAT тест') 'Подпапка\Второй файл_dv.mp4')) 'BAT не передал -Recurse для папки'
    }

    Test-Case 'Convert-DV.bat: DV_EXTRA_ARGS и перезапись только с -Force' {
        $scriptsDir = Join-Path $script:RepoRoot 'scripts'
        $convertBat = Join-Path $scriptsDir 'Convert-DV.bat'
        $batOut = Join-Path $script:TempRoot 'BAT env out with spaces'
        $batInput = Join-Path $script:TempRoot 'BAT env input.mkv'
        Copy-Item -LiteralPath $multiMkv -Destination $batInput

        $resEnv = Invoke-CmdCapture -BatchPath $convertBat -Arguments @($batInput) -Environment @{
            'DV_EXTRA_ARGS' = ('-OutDir "{0}" -Audio Copy' -f $batOut)
        }
        Assert-OutputSuccess $resEnv 'Convert-DV.bat с DV_EXTRA_ARGS'
        $envOut = Join-Path (Join-Path $batOut $script:TempFolderName) 'BAT env input_dv.mp4'
        Assert-True (Test-Path -LiteralPath $envOut) 'DV_EXTRA_ARGS с -OutDir не применён'

        Set-Content -LiteralPath $envOut -Value 'sentinel' -Encoding Ascii
        $resSkip = Invoke-CmdCapture -BatchPath $convertBat -Arguments @($batInput) -Environment @{
            'DV_EXTRA_ARGS' = ('-OutDir "{0}" -Audio Copy' -f $batOut)
        }
        Assert-OutputSuccess $resSkip 'Convert-DV.bat без -Force'
        Assert-Equal 'sentinel' ((Get-Content -LiteralPath $envOut -Raw).Trim()) 'без -Force существующий файл должен пропускаться'

        $resForce = Invoke-CmdCapture -BatchPath $convertBat -Arguments @(
            $batInput, '-OutDir', $batOut, '-Audio', 'Copy', '-Force'
        )
        Assert-OutputSuccess $resForce 'Convert-DV.bat с -Force'
        Assert-True ((Get-Content -LiteralPath $envOut -Raw).Trim() -ne 'sentinel') 'с -Force результат должен перезаписываться'
    }

    Test-Case 'Get-DV.bat через cmd.exe: несколько файлов, папка и DV_EXTRA_ARGS' {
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
        Assert-OutputSuccess $resMulti 'Get-DV.bat с несколькими файлами'
        Assert-Equal 2 ([regex]::Matches($resMulti.Output, '"Path"').Count) 'в JSON-выводе должно быть два файла'

        $resFolder = Invoke-CmdCapture -BatchPath $getBat -Arguments @($inspectDir) -Environment @{
            'DV_EXTRA_ARGS' = '-Json -NoDoviTool'
        }
        Assert-OutputSuccess $resFolder 'Get-DV.bat с папкой'
        Assert-Equal 2 ([regex]::Matches($resFolder.Output, '"Path"').Count) 'папка должна обходиться рекурсивно'
    }

    Test-Case 'BAT-обёртки: спецсимволы в путях и отсутствие дублирования -Recurse' {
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
        Assert-True (-not $resConvert.TimedOut) 'Convert-DV.bat не завершился при DV_NO_PAUSE=1'
        Assert-OutputSuccess $resConvert 'Convert-DV.bat со спецсимволами и явным -Recurse'
        $firstOut = Join-Path (Join-Path $specialOut 'BAT & 100% ! ^ (special)') 'First & 50% ! ^ (1)_dv.mp4'
        $secondOut = Join-Path (Join-Path (Join-Path $specialOut 'BAT & 100% ! ^ (special)') 'Sub & 50% ! ^ (nested)') 'Second & 25% ! ^ (2)_dv.mp4'
        Assert-True (Test-Path -LiteralPath $firstOut) 'BAT не создал результат для файла верхнего уровня со спецсимволами'
        Assert-True (Test-Path -LiteralPath $secondOut) 'BAT не создал результат для вложенного файла со спецсимволами'

        $resGet = Invoke-CmdCapture -BatchPath $getBat -Arguments @($specialDir) -Environment @{
            'DV_NO_PAUSE'   = '1'
            'DV_EXTRA_ARGS' = '-Recurse -Json -NoDoviTool'
        } -KeepStdinOpen -TimeoutSeconds 120
        Assert-True (-not $resGet.TimedOut) 'Get-DV.bat не завершился при DV_NO_PAUSE=1'
        Assert-OutputSuccess $resGet 'Get-DV.bat со спецсимволами и -Recurse в DV_EXTRA_ARGS'
        Assert-Equal 2 ([regex]::Matches($resGet.Output, '"Path"').Count) 'папка со спецсимволами должна обходиться рекурсивно без дублирования -Recurse'
    }

    Test-Case 'BAT-обёртки: DV_NO_PAUSE отключает ожидание клавиши' {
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
        Assert-True (-not $resConvert.TimedOut) 'Convert-DV.bat ждал нажатия клавиши при DV_NO_PAUSE=1'
        Assert-OutputSuccess $resConvert 'Convert-DV.bat с DV_NO_PAUSE=1'

        $resGet = Invoke-CmdCapture -BatchPath $getBat -Arguments @(
            $inputFile, '-NoDoviTool'
        ) -Environment @{
            'DV_NO_PAUSE' = '1'
        } -KeepStdinOpen -TimeoutSeconds 30
        Assert-True (-not $resGet.TimedOut) 'Get-DV.bat ждал нажатия клавиши при DV_NO_PAUSE=1'
        Assert-OutputSuccess $resGet 'Get-DV.bat с DV_NO_PAUSE=1'
    }

    Test-Case 'Логирование: -LogDir и -LogPath сохраняют параметры, версии, команды, этапы и итог' {
        $logDir = Join-Path $script:TempRoot 'Логи конвертации'
        $logOutDir = Join-Path $script:TempRoot 'out_logging'
        $res = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $logOutDir, '-LogDir', $logDir
        )
        Assert-OutputSuccess $res 'конвертация с -LogDir'
        Assert-Match $res.Output 'Лог: ' 'в выводе должен быть путь к логу'

        $logFiles = @(Get-ChildItem -LiteralPath $logDir -Filter '*.log' -File)
        Assert-Equal 1 $logFiles.Count 'в -LogDir должен создаваться один лог'
        $logText = Get-Content -LiteralPath $logFiles[0].FullName -Raw
        Assert-Match $logText '=== LG Dolby Vision Converter ===' 'заголовок лога'
        Assert-Match $logText '-Path: ' 'параметр Path в логе'
        Assert-Match $logText '-LogDir: ' 'параметр LogDir в логе'
        Assert-Match $logText 'Версии инструментов:' 'раздел версий инструментов'
        Assert-Match $logText 'ffmpeg: .*\[OK\]' 'версия ffmpeg в логе'
        Assert-Match $logText 'ffprobe: .*\[OK\]' 'версия ffprobe в логе'
        Assert-Match $logText 'dovi_tool: ' 'версия dovi_tool в логе'
        Assert-Match $logText 'Этап 1/2: Сборка MP4' 'этап сборки MP4 в логе'
        Assert-Match $logText 'Этап 2/2: Проверка результата' 'этап проверки в логе'
        Assert-Match $logText 'Команда: ".*ffmpeg' 'команда ffmpeg в логе'
        Assert-Match $logText '\| Output #0' 'вывод ffmpeg в логе'
        Assert-Match $logText 'Результат: успешно' 'итог по файлу в логе'
        Assert-Match $logText '\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\]' 'временные метки в логе'

        $explicitLog = Join-Path $script:TempRoot 'explicit-converter.log'
        $explicitOutDir = Join-Path $script:TempRoot 'out_logging_explicit'
        $resExplicit = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $explicitOutDir, '-LogPath', $explicitLog
        )
        Assert-OutputSuccess $resExplicit 'конвертация с -LogPath'
        Assert-True (Test-Path -LiteralPath $explicitLog) 'лог по -LogPath не создан'
        $explicitText = Get-Content -LiteralPath $explicitLog -Raw
        Assert-Match $explicitText 'Этап 1/2: Сборка MP4' 'этапы в явном логе'
        Assert-Match $explicitText 'Готово: успешно 1, пропущено 0, ошибок 0' 'итог запуска в явном логе'

        $resBoth = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $explicitOutDir, '-LogPath', $explicitLog, '-LogDir', $logDir
        )
        Assert-True ($resBoth.ExitCode -ne 0) 'одновременные -LogPath и -LogDir должны давать ошибку'
        Assert-Match $resBoth.Output 'Нельзя одновременно указывать -LogPath и -LogDir' 'сообщение о конфликте параметров лога'
    }

    Test-Case 'Логирование: при ошибке лог сохраняет команду, вывод и текст ошибки' {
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
        Assert-True ($res.ExitCode -ne 0) 'некорректный результат должен давать ошибку'
        Assert-Match $res.Output 'Проверка выходного файла не пройдена' 'ошибка проверки в консоли'
        Assert-Match $res.Output 'Лог: ' 'путь к логу при ошибке в консоли'

        Assert-True (Test-Path -LiteralPath $logPath) 'лог при ошибке должен сохраняться'
        $logText = Get-Content -LiteralPath $logPath -Raw
        Assert-Match $logText 'Команда: ".*ffmpeg' 'команда ffmpeg в логе ошибки'
        Assert-Match $logText '\| Output #0' 'вывод ffmpeg в логе ошибки'
        Assert-Match $logText 'ОШИБКА: Проверка выходного файла не пройдена' 'текст ошибки в логе'
        Assert-Match $logText 'профиль Dolby Vision 4' 'детали ошибки в логе'
        Assert-Match $logText 'Готово: успешно 0, пропущено 0, ошибок 1' 'итог с ошибкой в логе'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $outDir $script:TempFolderName) 'multi_dv.mp4'))) 'некорректный MP4 должен удаляться'
    }

    Test-Case 'Режимы -Quiet и -Verbose управляют выводом в консоль' {
        $quietOut = Join-Path $script:TempRoot 'out_quiet'
        $resQuiet = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $quietOut, '-Quiet'
        )
        Assert-OutputSuccess $resQuiet 'конвертация с -Quiet'
        Assert-True (Test-Path -LiteralPath (Join-Path (Join-Path $quietOut $script:TempFolderName) 'multi_dv.mp4')) 'MP4 при -Quiet не создан'
        Assert-True ($resQuiet.Output -notmatch 'Этап') '-Quiet не должен выводить этапы'
        Assert-True ($resQuiet.Output -notmatch 'Видео:') '-Quiet не должен выводить сводку по дорожкам'
        Assert-True ($resQuiet.Output -notmatch 'Проверка: OK') '-Quiet не должен выводить строку проверки'
        Assert-Match $resQuiet.Output 'Готово: успешно 1, пропущено 0, ошибок 0' 'итоговая сводка при -Quiet'

        $verboseOut = Join-Path $script:TempRoot 'out_verbose'
        $resVerbose = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $verboseOut, '-Verbose'
        )
        Assert-OutputSuccess $resVerbose 'конвертация с -Verbose'
        Assert-Match $resVerbose.Output 'Параметры запуска:' 'параметры запуска при -Verbose'
        Assert-Match $resVerbose.Output 'Версии инструментов:' 'версии инструментов при -Verbose'
        Assert-Match $resVerbose.Output 'Этап 1/2: Сборка MP4' 'этапы при -Verbose'
        Assert-Match $resVerbose.Output 'Команда: ".*ffmpeg' 'команда ffmpeg при -Verbose'

        $conflictOut = Join-Path $script:TempRoot 'out_quiet_verbose'
        $resConflict = Invoke-ScriptCapture -ScriptPath $script:ConverterPath -Arguments @(
            '-Path', $multiMkv, '-OutDir', $conflictOut, '-Quiet', '-Verbose'
        )
        Assert-True ($resConflict.ExitCode -ne 0) 'одновременные -Quiet и -Verbose должны давать ошибку'
        Assert-Match $resConflict.Output 'Нельзя одновременно использовать -Quiet и -Verbose' 'сообщение о конфликте режимов'
    }

    Write-Host ("Итого: PASS {0}, FAIL {1}" -f $script:Passed, $script:Failed)
    if ($script:Failed -gt 0) { $exitCode = 1 }
} finally {
    if ($script:TempRoot -and (Test-Path -LiteralPath $script:TempRoot)) {
        Remove-Item -LiteralPath $script:TempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

exit $exitCode
