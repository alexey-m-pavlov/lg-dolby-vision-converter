# Общие вспомогательные функции скриптов конвертации и инспекции Dolby Vision.

# Версия скриптов проекта (SemVer); синхронизируется с тегом релиза и CHANGELOG.md.
$script:ScriptVersion = '1.2.0'

# Возвращает версию скриптов проекта
function Get-ScriptVersion {
    return $script:ScriptVersion
}

# Поиск внешнего инструмента рядом со скриптами или в PATH
function Resolve-Tool {
    param([string]$Name, [switch]$Optional)

    $local = Join-Path $PSScriptRoot ($Name + '.exe')
    if (Test-Path -LiteralPath $local) { return $local }

    foreach ($candidate in @($Name, ($Name + '.exe'))) {
        $cmd = Get-Command $candidate -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { return $cmd.Source }
    }

    if ($Optional) { return $null }

    throw "Не найден $Name. Установите FFmpeg (ffmpeg + ffprobe) в PATH или положите .exe рядом со скриптом."
}

# Экранирование одного аргумента по правилам Windows CRT/CommandLineToArgvW
function ConvertTo-ProcessArgument {
    param([string]$Value)

    if ($Value -eq '') { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    $backslashes = 0
    for ($i = 0; $i -lt $Value.Length; $i++) {
        $ch = $Value[$i]
        if ($ch -eq '\') {
            $backslashes++
            continue
        }
        if ($ch -eq '"') {
            # Удваиваем обратные слэши перед кавычкой и экранируем саму кавычку
            if ($backslashes -gt 0) {
                [void]$builder.Append('\', $backslashes * 2)
                $backslashes = 0
            }
            [void]$builder.Append('\"')
            continue
        }
        if ($backslashes -gt 0) {
            [void]$builder.Append('\', $backslashes)
            $backslashes = 0
        }
        [void]$builder.Append($ch)
    }
    # Завершающие обратные слэши удваиваются, чтобы не экранировать закрывающую кавычку
    if ($backslashes -gt 0) {
        [void]$builder.Append('\', $backslashes * 2)
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

# Сборка строки аргументов для процесса .NET без потери путей с пробелами и спецсимволами
function ConvertTo-ProcessArguments {
    param([string[]]$Arguments)

    $parts = foreach ($arg in $Arguments) {
        ConvertTo-ProcessArgument ([string]$arg)
    }
    return ($parts -join ' ')
}

# Завершение процесса вместе со всеми дочерними процессами
function Stop-ProcessTree {
    param([System.Diagnostics.Process]$Process)

    if ($null -eq $Process) { return }

    $processId = 0
    try { $processId = $Process.Id } catch { $processId = 0 }

    # В Windows PowerShell (.NET Framework) нет Process.Kill(entireProcessTree),
    # поэтому дерево процессов завершается через taskkill /T /F.
    if ($processId -gt 0 -and $env:OS -eq 'Windows_NT') {
        $taskkillPath = Join-Path $env:SystemRoot 'System32\taskkill.exe'
        if (Test-Path -LiteralPath $taskkillPath) {
            try {
                $killPsi = New-Object System.Diagnostics.ProcessStartInfo
                $killPsi.FileName = $taskkillPath
                $killPsi.Arguments = ("/PID {0} /T /F" -f $processId)
                $killPsi.UseShellExecute = $false
                $killPsi.CreateNoWindow = $true
                $killPsi.RedirectStandardOutput = $true
                $killPsi.RedirectStandardError = $true
                $killer = [System.Diagnostics.Process]::Start($killPsi)
                try { [void]$killer.WaitForExit(5000) } finally {
                    try { $killer.Dispose() } catch { $null = $_ }
                }
            } catch {
                $null = $_
            }
        }
    }

    try { $Process.Kill() } catch { $null = $_ }
    try { [void]$Process.WaitForExit(5000) } catch { $null = $_ }
}

# Запуск внешнего инструмента с UTF-8 выводом и необязательным таймаутом
function Invoke-Capture {
    param(
        [string]$Exe,
        [string[]]$Arguments,
        [int]$TimeoutSeconds = 0
    )

    # ffprobe/dovi_tool выводят UTF-8; читаем stdout сразу в UTF-8, не завися от консоли.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = ConvertTo-ProcessArguments $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $psi.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)

    # Запуск процесса и чтение stdout/stderr без блокировки
    $proc = $null
    $timedOut = $false
    $text = ''
    $errorText = ''
    $code = -1
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()

        if ($TimeoutSeconds -gt 0) {
            $finished = $proc.WaitForExit($TimeoutSeconds * 1000)
        } else {
            $proc.WaitForExit()
            $finished = $true
        }

        if (-not $finished) {
            $timedOut = $true
            Stop-ProcessTree -Process $proc
        } else {
            $proc.WaitForExit()
        }

        # Дожидаемся закрытия потоков после завершения процесса или его дерева
        if ($stdoutTask) {
            try { [void]$stdoutTask.Wait(2000) } catch { $null = $_ }
            if ($stdoutTask.IsCompleted) {
                try { $text = $stdoutTask.Result } catch { $text = '' }
            }
        }
        if ($stderrTask) {
            try { [void]$stderrTask.Wait(2000) } catch { $null = $_ }
            if ($stderrTask.IsCompleted) {
                try { $errorText = $stderrTask.Result } catch { $errorText = '' }
            }
        }

        # Код -2 означает превышение таймаута, -1 — ошибку запуска
        if ($timedOut) {
            $code = -2
        } else {
            $code = $proc.ExitCode
        }
    } catch {
        $text = ''
        $errorText = $_.Exception.Message
        $code = -1
    } finally {
        if ($proc) {
            try { $proc.Dispose() } catch { $null = $_ }
        }
    }

    return [pscustomobject]@{
        ExitCode      = $code
        Output        = $text
        StandardError = $errorText
        TimedOut      = $timedOut
    }
}

# Чтение метаданных через ffprobe
function Get-MediaProbe {
    param(
        [string]$File,
        [string]$FfprobePath
    )

    $res = Invoke-Capture -Exe $FfprobePath -Arguments @(
        '-v', 'error', '-print_format', 'json',
        '-show_streams', '-show_format', '-show_chapters', '-i', $File
    )

    if ($res.ExitCode -ne 0 -or -not $res.Output) {
        $details = @()
        $stderrText = ([string]$res.StandardError).Trim()
        if ($stderrText) { $details += $stderrText }
        $stdoutText = ([string]$res.Output).Trim()
        if ($stdoutText) { $details += $stdoutText }
        throw ("ffprobe не смог прочитать файл: {0}`n{1}" -f $File, ($details -join "`n"))
    }

    return ($res.Output | ConvertFrom-Json)
}

# Чтение целочисленного флага из свойства объекта ffprobe
function Get-ObjectFlagValue {
    param($Object, [string]$Name)

    if ($null -eq $Object) { return $null }
    $prop = $Object.PSObject.Properties[$Name]
    if (-not $prop -or $null -eq $prop.Value) { return $null }
    return [int]$prop.Value
}

# Поиск DOVI configuration record в side_data видеопотока
function Get-DvSideData {
    param($Video)

    if ($null -eq $Video) { return $null }
    return @($Video.side_data_list | Where-Object {
        $_ -and ($_.side_data_type -match 'DOVI' -or ($_.PSObject.Properties.Name -contains 'dv_profile'))
    }) | Select-Object -First 1
}

# Подпись профиля Dolby Vision (например, 8.1 для Profile 8 + HDR10)
function Get-DvProfileLabel {
    param($DvProfile, $Compat)

    if ($null -eq $DvProfile) { return $null }
    if ([int]$DvProfile -eq 8 -and $null -ne $Compat) {
        switch ([int]$Compat) {
            1 { return '8.1' }
            2 { return '8.2' }
            4 { return '8.4' }
            default { return ('8 (compat {0})' -f $Compat) }
        }
    }
    return [string]$DvProfile
}

# Поддерживаемые LG профили Dolby Vision: 5 и 8.x, Profile 7 после преобразования в 8.1
function Get-LgSupportedDvProfilesText {
    return 'Profile 5 и 8.x; Profile 7 — после преобразования в 8.1 через dovi_tool'
}

# Классификация профиля Dolby Vision относительно поддержки LG
function Get-DvProfileSupport {
    param($DvProfile)

    if ($null -eq $DvProfile) {
        return [pscustomobject]@{ Status = 'unknown'; Supported = $false; RequiresConversion = $false }
    }

    switch ([int]$DvProfile) {
        5 { return [pscustomobject]@{ Status = 'supported'; Supported = $true; RequiresConversion = $false } }
        8 { return [pscustomobject]@{ Status = 'supported'; Supported = $true; RequiresConversion = $false } }
        7 { return [pscustomobject]@{ Status = 'convert'; Supported = $true; RequiresConversion = $true } }
        default { return [pscustomobject]@{ Status = 'unsupported'; Supported = $false; RequiresConversion = $false } }
    }
}

# Разбор JSON-вывода dovi_tool info -f 0
function ConvertFrom-DoviInfoJson {
    param([string]$Text)

    if (-not $Text) { return $null }
    $start = $Text.IndexOf('{')
    $end = $Text.LastIndexOf('}')
    if ($start -lt 0 -or $end -le $start) { return $null }

    try {
        $obj = $Text.Substring($start, $end - $start + 1) | ConvertFrom-Json
    } catch {
        return $null
    }
    if ($null -eq $obj) { return $null }

    $prop = $obj.PSObject.Properties['dovi_profile']
    if (-not $prop -or $null -eq $prop.Value) { return $null }

    $dvProfile = 0
    if ([int]::TryParse([string]$prop.Value, [ref]$dvProfile) -and $dvProfile -gt 0) {
        return $dvProfile
    }
    return $null
}

# Проверка корректности DOVI configuration record из ffprobe
function Test-DvConfigValid {
    param($Side)

    if ($null -eq $Side) { return $false }

    $profileProp = $Side.PSObject.Properties['dv_profile']
    if (-not $profileProp -or $null -eq $profileProp.Value) { return $false }
    $dvProfile = 0
    if (-not [int]::TryParse([string]$profileProp.Value, [ref]$dvProfile) -or $dvProfile -le 0) { return $false }

    $verProp = $Side.PSObject.Properties['dv_version_major']
    if ($verProp -and $null -ne $verProp.Value) {
        $ver = 0
        if ([int]::TryParse([string]$verProp.Value, [ref]$ver) -and $ver -lt 1) { return $false }
    }
    return $true
}

# Определение типа контейнера для вердиктов и fallback
function Get-ContainerKind {
    param([string]$FormatName, [string]$File)

    $fmt = [string]$FormatName
    $ext = ''
    if ($File) { $ext = [IO.Path]::GetExtension($File).ToLowerInvariant() }

    if ($fmt -like 'matroska*' -or $fmt -like 'webm*' -or $ext -eq '.mkv' -or $ext -eq '.webm') {
        return 'MKV'
    }
    if ($fmt -like '*mp4*' -or $fmt -like '*m4v*' -or $fmt -like '*3gp*' -or $ext -eq '.mov' -or $ext -eq '.mp4' -or $ext -eq '.m4v') {
        if ($ext -eq '.mov') { return 'MOV' }
        return 'MP4'
    }
    if ($ext -eq '.mov') { return 'MOV' }
    if ($fmt) { return $fmt }
    return '—'
}

# Признак DV-тега HEVC в MP4/MOV
function Test-DvCodecTag {
    param([string]$Tag)

    return (@('dvh1', 'dvhe') -contains ([string]$Tag).ToLowerInvariant())
}

# Лёгкий предварительный фильтр для fallback-запуска dovi_tool:
# только HEVC в MKV; для MP4/MOV проверяются тег и DOVI configuration record.
function Test-DvFallbackCandidate {
    param($Video, [string]$ContainerKind)

    if ($null -eq $Video -or [string]$Video.codec_name -ne 'hevc') { return $false }
    return ($ContainerKind -eq 'MKV')
}

# Извлечение первого RPU через dovi_tool и определение профиля по JSON
function Get-DoviRpuProfile {
    param(
        [string]$File,
        [string]$DoviToolPath,
        [int]$TimeoutSeconds = 0
    )

    # Без dovi_tool fallback невозможен
    if (-not $DoviToolPath) {
        return [pscustomobject]@{ Profile = $null; Status = 'dovi_tool_missing'; ErrorText = '' }
    }

    # Извлекаем первый RPU во временный файл
    $rpu = Join-Path ([IO.Path]::GetTempPath()) ('rpu_' + [guid]::NewGuid().ToString('N') + '.bin')
    try {
        $extract = Invoke-Capture -Exe $DoviToolPath -Arguments @(
            'extract-rpu', '-l', '1', '-i', $File, '-o', $rpu
        ) -TimeoutSeconds $TimeoutSeconds
        if ($extract.TimedOut) {
            return [pscustomobject]@{ Profile = $null; Status = 'timeout'; ErrorText = ([string]$extract.StandardError).Trim() }
        }
        if ($extract.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $rpu)) {
            # Отсутствие RPU подтверждается сообщением dovi_tool; прочие ошибки неопределённы
            $extractText = (([string]$extract.Output) + "`n" + ([string]$extract.StandardError)).Trim()
            if ($extractText -match 'No RPU was found' -or -not $extractText) {
                return [pscustomobject]@{ Profile = $null; Status = 'no_rpu'; ErrorText = $extractText }
            }
            $errorText = ([string]$extract.StandardError).Trim()
            if (-not $errorText) { $errorText = $extractText }
            return [pscustomobject]@{ Profile = $null; Status = 'error'; ErrorText = $errorText }
        }

        # Читаем JSON-описание RPU и извлекаем профиль
        $info = Invoke-Capture -Exe $DoviToolPath -Arguments @('info', '-f', '0', '-i', $rpu) -TimeoutSeconds $TimeoutSeconds
        if ($info.TimedOut) {
            return [pscustomobject]@{ Profile = $null; Status = 'timeout'; ErrorText = ([string]$info.StandardError).Trim() }
        }

        $dvProfile = ConvertFrom-DoviInfoJson $info.Output
        if ($null -ne $dvProfile) {
            return [pscustomobject]@{ Profile = $dvProfile; Status = 'found'; ErrorText = '' }
        }
        $infoError = ([string]$info.StandardError).Trim()
        if (-not $infoError) {
            $infoError = ([string]$info.Output).Trim()
            if ($infoError -and $infoError.Length -gt 200) { $infoError = $infoError.Substring(0, 200) }
        }
        return [pscustomobject]@{ Profile = $null; Status = 'parse_failed'; ErrorText = $infoError }
    } finally {
        if (Test-Path -LiteralPath $rpu) {
            Remove-Item -LiteralPath $rpu -Force -ErrorAction SilentlyContinue
        }
    }
}

# Определение Dolby Vision: из side_data/тега или через RPU (dovi_tool с таймаутом)
function Get-DvInfo {
    param(
        $Video,
        [string]$File,
        [string]$FormatName = '',
        [string]$ContainerKind = '',
        [bool]$NoDoviTool = $false,
        [int]$DoviTimeoutSeconds = 10,
        [string]$DoviToolPath = ''
    )

    if (-not $ContainerKind) {
        $ContainerKind = Get-ContainerKind -FormatName $FormatName -File $File
    }
    if ($DoviTimeoutSeconds -le 0) { $DoviTimeoutSeconds = 10 }

    $tag = [string]$Video.codec_tag_string
    if (-not $tag -or $tag -match '^\[0\]') { $tag = '' }

    $side = Get-DvSideData -Video $Video

    # Профиль из DOVI configuration record в side_data
    if ($side) {
        $dvProfile = if ($null -ne $side.dv_profile) { [int]$side.dv_profile } else { $null }
        $compat = Get-ObjectFlagValue $side 'dv_bl_signal_compatibility_id'
        $configValid = Test-DvConfigValid $side
        return [pscustomobject]@{
            HasDv           = $true
            Profile         = $dvProfile
            ProfileLabel    = Get-DvProfileLabel $dvProfile $compat
            Level           = if ($null -ne $side.dv_level) { [int]$side.dv_level } else { $null }
            BlPresent       = Get-ObjectFlagValue $side 'bl_present_flag'
            ElPresent       = Get-ObjectFlagValue $side 'el_present_flag'
            RpuPresent      = Get-ObjectFlagValue $side 'rpu_present_flag'
            BlCompat        = $compat
            HasConfigRecord = $true
            ConfigValid     = $configValid
            CodecTag        = $tag
            ContainerKind   = $ContainerKind
            Source          = 'side_data (DOVI configuration record)'
            FallbackStatus  = ''
            DetectionStatus = 'found'
            CheckIncomplete = $false
            ErrorText       = ''
        }
    }

    # DV-тег без записи конфигурации — лёгкий признак проблемы, без запуска dovi_tool
    if (Test-DvCodecTag $tag) {
        return [pscustomobject]@{
            HasDv           = $true
            Profile         = $null
            ProfileLabel    = $null
            Level           = $null
            BlPresent       = $null
            ElPresent       = $null
            RpuPresent      = $null
            BlCompat        = $null
            HasConfigRecord = $false
            ConfigValid     = $false
            CodecTag        = $tag
            ContainerKind   = $ContainerKind
            Source          = ("тег видеопотока '{0}' (DOVI configuration record отсутствует)" -f $tag)
            FallbackStatus  = 'not_applicable'
            DetectionStatus = 'found'
            CheckIncomplete = $false
            ErrorText       = ''
        }
    }

    # Fallback-определение профиля по первому RPU
    $fallbackStatus = ''
    $fallbackError = ''
    $checkIncomplete = $false

    if ($NoDoviTool) {
        $fallbackStatus = 'disabled'
    } elseif (-not (Test-DvFallbackCandidate -Video $Video -ContainerKind $ContainerKind)) {
        $fallbackStatus = 'not_applicable'
    } elseif (-not $DoviToolPath) {
        $fallbackStatus = 'dovi_tool_missing'
    } else {
        $rpuResult = Get-DoviRpuProfile -File $File -DoviToolPath $DoviToolPath -TimeoutSeconds $DoviTimeoutSeconds
        if ($rpuResult.Status -eq 'timeout') {
            $fallbackStatus = 'timeout'
            $fallbackError = [string]$rpuResult.ErrorText
            $checkIncomplete = $true
        } elseif ($rpuResult.Status -eq 'found') {
            $dvProfile = [int]$rpuResult.Profile
            return [pscustomobject]@{
                HasDv           = $true
                Profile         = $dvProfile
                ProfileLabel    = Get-DvProfileLabel $dvProfile $null
                Level           = $null
                BlPresent       = $null
                ElPresent       = $null
                RpuPresent      = $null
                BlCompat        = $null
                HasConfigRecord = $false
                ConfigValid     = $false
                CodecTag        = $tag
                ContainerKind   = $ContainerKind
                Source          = 'dovi_tool (RPU, JSON)'
                FallbackStatus  = 'found'
                DetectionStatus = 'found'
                CheckIncomplete = $false
                ErrorText       = ''
            }
        } else {
            $fallbackStatus = $rpuResult.Status
            $fallbackError = [string]$rpuResult.ErrorText
        }
    }

    # Явный статус определения DV: подтверждённое отсутствие и неполная проверка различаются
    $detectionStatus = 'unknown'
    if ($fallbackStatus -eq 'not_applicable' -or $fallbackStatus -eq 'no_rpu') {
        $detectionStatus = 'not_found'
    } elseif ($fallbackStatus -eq 'disabled') {
        $detectionStatus = 'disabled'
    } elseif ($fallbackStatus -eq 'dovi_tool_missing') {
        $detectionStatus = 'tool_missing'
    } elseif ($fallbackStatus -eq 'timeout') {
        $detectionStatus = 'timeout'
    } elseif ($fallbackStatus -eq 'parse_failed' -or $fallbackStatus -eq 'error') {
        $detectionStatus = 'error'
    }
    $checkIncomplete = ($detectionStatus -ne 'found' -and $detectionStatus -ne 'not_found')

    # Формирование результата без подтверждённого Dolby Vision
    $source = '—'
    $errorDetail = ($fallbackError -replace '\r?\n', ' ').Trim()
    if ($fallbackStatus -eq 'timeout') { $source = 'dovi_tool (таймаут)' }
    elseif ($fallbackStatus -eq 'disabled') { $source = '— (dovi_tool отключён)' }
    elseif ($fallbackStatus -eq 'dovi_tool_missing') { $source = '— (dovi_tool не найден)' }
    elseif ($fallbackStatus -eq 'parse_failed' -or $fallbackStatus -eq 'error') {
        $source = 'dovi_tool (ошибка определения)'
        if ($errorDetail) { $source += ': ' + $errorDetail }
    } elseif ($fallbackStatus -eq 'no_rpu') { $source = 'dovi_tool (RPU не найден)' }

    return [pscustomobject]@{
        HasDv           = $false
        Profile         = $null
        ProfileLabel    = $null
        Level           = $null
        BlPresent       = $null
        ElPresent       = $null
        RpuPresent      = $null
        BlCompat        = $null
        HasConfigRecord = $false
        ConfigValid     = $false
        CodecTag        = $tag
        ContainerKind   = $ContainerKind
        Source          = $source
        FallbackStatus  = $fallbackStatus
        DetectionStatus = $detectionStatus
        CheckIncomplete = $checkIncomplete
        ErrorText       = $errorDetail
    }
}
