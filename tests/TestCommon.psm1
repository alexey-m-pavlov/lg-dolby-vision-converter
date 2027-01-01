# Общие помощники интеграционных Pester-тестов.
# Модуль не содержит тестовых кейсов и самодельных Assert-функций.

$script:RepoRoot = Split-Path -Parent $PSScriptRoot
$script:MockRoot = Join-Path $PSScriptRoot 'mocks'
$script:PsExe = (Get-Process -Id $PID).Path
$script:RealFfmpeg = $null
$script:RealFfprobe = $null

function Invoke-External {
    <#
    .SYNOPSIS
        Запускает внешний процесс и возвращает код возврата и объединённый вывод.
    #>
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
    <#
    .SYNOPSIS
        Находит реальный исполняемый файл инструмента в PATH.
    #>
    param([string]$Name)

    $cmd = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cmd) {
        throw ("Не найден {0}. Установите FFmpeg и добавьте его в PATH." -f $Name)
    }
    return $cmd.Source
}

function Initialize-TestEnvironment {
    <#
    .SYNOPSIS
        Проверяет FFmpeg 9.x и сохраняет пути к реальным ffmpeg и ffprobe.
    #>
    # Проверяет наличие FFmpeg 9.x и кэширует пути к реальным инструментам
    $ffmpeg = Resolve-RealTool 'ffmpeg'
    $ffprobe = Resolve-RealTool 'ffprobe'

    $versionCheck = Invoke-External -Exe $ffmpeg -Arguments @('-version')
    if ($versionCheck.ExitCode -ne 0 -or $versionCheck.Output -notmatch 'ffmpeg version (\d+)') {
        throw ("Не удалось определить версию ffmpeg: {0}" -f $versionCheck.Output)
    }
    if ([int]$Matches[1] -lt 9) {
        throw ("Для интеграционных тестов требуется FFmpeg 9.x, найден ffmpeg {0}.x." -f $Matches[1])
    }

    $script:RealFfmpeg = $ffmpeg
    $script:RealFfprobe = $ffprobe
    return [pscustomobject]@{
        Ffmpeg  = $ffmpeg
        Ffprobe = $ffprobe
    }
}

function Get-TestMockRoot {
    <#
    .SYNOPSIS
        Возвращает путь к каталогу моков тестов.
    #>
    return $script:MockRoot
}

function Invoke-ScriptCapture {
    <#
    .SYNOPSIS
        Запускает PowerShell-скрипт в отдельном процессе с перехватом вывода и окружения.
    #>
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
    <#
    .SYNOPSIS
        Запускает BAT-обёртку через cmd.exe с перехватом вывода и кода возврата.
    #>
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
    <#
    .SYNOPSIS
        Читает метаданные медиафайла реальным ffprobe.
    #>
    param([string]$File)

    $ffprobe = if ($script:RealFfprobe) { $script:RealFfprobe } else { Resolve-RealTool 'ffprobe' }
    $res = Invoke-External -Exe $ffprobe -Arguments @(
        '-v', 'error', '-print_format', 'json', '-show_streams', '-show_format', '-i', $File
    )
    if ($res.ExitCode -ne 0 -or -not $res.Output) {
        throw ("ffprobe не смог прочитать '{0}': {1}" -f $File, $res.Output)
    }
    return ($res.Output | ConvertFrom-Json)
}

function ConvertFrom-JsonOutput {
    <#
    .SYNOPSIS
        Преобразует JSON-вывод в массив объектов.
    #>
    param([string]$Text)

    $raw = $Text | ConvertFrom-Json
    if ($null -eq $raw) { return @() }
    if ($raw -is [System.Array]) { return $raw }
    return @($raw)
}

function Get-DirectorySnapshot {
    <#
    .SYNOPSIS
        Создаёт снимок состава файлов и каталогов для проверки побочных эффектов.
    #>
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
    <#
    .SYNOPSIS
        Создаёт синтетический MKV с тремя аудиодорожками через ffmpeg lavfi.
    #>
    param([string]$Path)

    $ffmpeg = if ($script:RealFfmpeg) { $script:RealFfmpeg } else { Resolve-RealTool 'ffmpeg' }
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
    $res = Invoke-External -Exe $ffmpeg -Arguments $ffmpegArgs
    if ($res.ExitCode -ne 0) {
        throw ("Не удалось создать синтетический MKV с аудиодорожками: {0}" -f $res.Output)
    }
}

function New-SubtitleFixture {
    <#
    .SYNOPSIS
        Создаёт синтетический MKV с текстовыми субтитрами через ffmpeg lavfi.
    #>
    param([string]$Path)

    $ffmpeg = if ($script:RealFfmpeg) { $script:RealFfmpeg } else { Resolve-RealTool 'ffmpeg' }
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
        $res = Invoke-External -Exe $ffmpeg -Arguments $ffmpegArgs
        if ($res.ExitCode -ne 0) {
            throw ("Не удалось создать синтетический MKV с субтитрами: {0}" -f $res.Output)
        }
    } finally {
        Remove-Item -LiteralPath $srtPath -Force -ErrorAction SilentlyContinue
    }
}

Export-ModuleMember -Function @(
    'Invoke-External',
    'Resolve-RealTool',
    'Initialize-TestEnvironment',
    'Get-TestMockRoot',
    'Invoke-ScriptCapture',
    'Invoke-CmdCapture',
    'Get-RealProbe',
    'ConvertFrom-JsonOutput',
    'Get-DirectorySnapshot',
    'New-MultiAudioFixture',
    'New-SubtitleFixture'
)
