<#
.SYNOPSIS
    Показывает информацию о Dolby Vision, видео, аудио и субтитрах в MKV/MP4.

.DESCRIPTION
    Служебный read-only скрипт для анализа одного или нескольких файлов.
    Читает метаданные через ffprobe, при необходимости уточняет профиль Dolby Vision
    через dovi_tool с ограничением времени. Для MP4/MOV проверяет тег видеопотока
    и корректность DOVI configuration record. Выводит профиль и флаги DV, параметры
    видео и HDR10, аудиодорожки с ID/языком/описанием/форматом, субтитры и итоговую
    оценку совместимости с LG webOS / MP4.

.PARAMETER Path
    Файл, несколько файлов или папка с MKV/MP4/M4V/MOV. Обязательный параметр.

.PARAMETER Recurse
    Рекурсивно обходить вложенные папки.

.PARAMETER Json
    Вывести результат в формате JSON вместо текстового отчёта.

.PARAMETER NoDoviTool
    Не запускать dovi_tool для fallback-определения профиля по RPU. Ускоряет проверку
    больших файлов, но профиль DV вне DOVI configuration record останется неизвестным.

.PARAMETER DoviTimeoutSeconds
    Таймаут одного вызова dovi_tool в секундах (по умолчанию 10). При превышении
    процесс останавливается, а проверка RPU помечается как незавершённая.

.EXAMPLE
    .\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies\movie.mkv"

    Покажет подробный отчёт по одному файлу.

.EXAMPLE
    .\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies" -Recurse

    Проверит все MKV/MP4/M4V/MOV в папке рекурсивно и покажет сводку.

.EXAMPLE
    .\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies\movie.mkv" -Json

    Выведет данные в машинно-читаемом формате JSON.

.EXAMPLE
    .\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies" -Recurse -NoDoviTool

    Быстро проверит папку без запуска dovi_tool.

.EXAMPLE
    .\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies\a.mkv","D:\Movies\b.mkv" -Json

    Проверит несколько файлов за один запуск и выведет JSON.

.NOTES
    Требования: Windows PowerShell 5.1+, FFprobe из состава FFmpeg 9.x.
    dovi_tool.exe опционален и нужен только для fallback-определения профиля DV
    в MKV при отсутствии DOVI configuration record. Скрипт сохраняется в UTF-8 with BOM.
    При запуске из cmd.exe указывайте -File перед путём к скрипту, чтобы кавычки
    в путях с пробелами не терялись: powershell.exe -File .\Get-DolbyVisionInfo.ps1 -Path "...".
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$Path,

    [switch]$Recurse,
    [switch]$Json,
    [switch]$NoDoviTool,

    [ValidateRange(1, 600)]
    [int]$DoviTimeoutSeconds = 10
)

$ErrorActionPreference = 'Stop'

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Import-Module -Name (Join-Path $scriptDir 'Common.psm1') -Force

# При dot-source (например, для тестов) внешние инструменты не требуются.
$isDotSourced = ($MyInvocation.InvocationName -eq '.')
if (-not $isDotSourced) {
    $script:Ffprobe  = Resolve-Tool 'ffprobe'
    $script:DoviTool = Resolve-Tool 'dovi_tool' -Optional
}

# Преобразование и форматирование значений ffprobe
function ConvertTo-Decimal {
    param($Value)

    if ($null -eq $Value) { return $null }
    if ($Value -is [double] -or $Value -is [single] -or $Value -is [decimal] -or
        $Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or $Value -is [byte]) {
        return [double]$Value
    }

    $text = ([string]$Value).Trim()
    if (-not $text) { return $null }

    if ($text -match '^\s*(-?\d+(?:\.\d+)?)\s*/\s*(-?\d+(?:\.\d+)?)\s*$') {
        $num = [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture)
        $den = [double]::Parse($Matches[2], [Globalization.CultureInfo]::InvariantCulture)
        if ($den -eq 0) { return $null }
        return $num / $den
    }

    $parsed = 0.0
    if ([double]::TryParse($text, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        return $parsed
    }
    return $null
}

# Форматирование числа с инвариантной культурой
function Format-Number {
    param($Value, [string]$Format = '0.##')

    $num = ConvertTo-Decimal $Value
    if ($null -eq $num) { return '—' }
    return $num.ToString($Format, [Globalization.CultureInfo]::InvariantCulture)
}

# Форматирование размера файла
function Format-Size {
    param($Bytes)

    $num = ConvertTo-Decimal $Bytes
    if ($null -eq $num -or $num -le 0) { return '—' }

    $units = @('Б', 'КБ', 'МБ', 'ГБ', 'ТБ')
    $idx = 0
    while ($num -ge 1024 -and $idx -lt ($units.Count - 1)) {
        $num = $num / 1024
        $idx++
    }

    if ($idx -eq 0) { return ('{0:0} {1}' -f $num, $units[$idx]) }
    return [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:0.##} {1}', $num, $units[$idx])
}

# Форматирование длительности в часы/минуты/секунды
function Format-Duration {
    param($Seconds)

    $num = ConvertTo-Decimal $Seconds
    if ($null -eq $num -or $num -lt 0) { return '—' }

    $ts = [TimeSpan]::FromSeconds([double]$num)
    if ($ts.TotalHours -ge 1) {
        return ('{0:00}:{1:00}:{2:00}' -f [int][Math]::Floor($ts.TotalHours), $ts.Minutes, $ts.Seconds)
    }
    return ('{0:00}:{1:00}' -f $ts.Minutes, $ts.Seconds)
}

# Форматирование битрейта в Мбит/с или кбит/с
function Format-Bitrate {
    param($BitsPerSecond)

    $num = ConvertTo-Decimal $BitsPerSecond
    if ($null -eq $num -or $num -le 0) { return '—' }
    if ($num -ge 1000000) {
        return [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:0.##} Мбит/с', ($num / 1000000))
    }
    return [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:0} кбит/с', ($num / 1000))
}

# Форматирование частоты дискретизации аудио
function Format-SampleRate {
    param($Rate)

    $num = ConvertTo-Decimal $Rate
    if ($null -eq $num -or $num -le 0) { return '—' }
    if (($num % 1000) -eq 0) { return ('{0} кГц' -f [int]($num / 1000)) }
    return [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:0.#} кГц', ($num / 1000))
}

# Форматирование частоты кадров видео
function Format-Fps {
    param($Stream)

    foreach ($candidate in @($Stream.avg_frame_rate, $Stream.r_frame_rate)) {
        $fps = ConvertTo-Decimal $candidate
        if ($null -ne $fps -and $fps -gt 0 -and $fps -lt 1000) {
            return $fps.ToString('0.###', [Globalization.CultureInfo]::InvariantCulture)
        }
    }
    return '—'
}

# Форматирование каналов аудио
function Format-Channels {
    param($Stream)

    if ($Stream.channel_layout) {
        $layout = ([string]$Stream.channel_layout) -replace '\(.*\)', ''
        $layout = $layout.Trim()
        if ($layout) { return $layout }
    }
    if ($Stream.channels) { return ('{0} ch' -f $Stream.channels) }
    return '—'
}

# Поиск значения тега без учёта регистра
function Get-TagValue {
    param($Object, [string[]]$Names)

    if ($null -eq $Object -or $null -eq $Object.tags) { return $null }

    foreach ($name in $Names) {
        $prop = $Object.tags.PSObject.Properties[$name]
        if ($prop -and $null -ne $prop.Value) {
            $val = ([string]$prop.Value).Trim()
            if ($val) { return $val }
        }
    }

    foreach ($prop in $Object.tags.PSObject.Properties) {
        foreach ($name in $Names) {
            if ($prop.Name -ieq $name -and $null -ne $prop.Value) {
                $val = ([string]$prop.Value).Trim()
                if ($val) { return $val }
            }
        }
    }

    return $null
}

# Получение битрейта потока из поля или тегов
function Get-StreamBitrate {
    param($Stream)

    $direct = ConvertTo-Decimal $Stream.bit_rate
    if ($null -ne $direct -and $direct -gt 0) { return $direct }

    $bps = Get-TagValue $Stream @('BPS')
    if (-not $bps -and $Stream.tags) {
        foreach ($prop in $Stream.tags.PSObject.Properties) {
            if ($prop.Name -match '^BPS(-\w+)?$' -and $prop.Value) {
                $bps = [string]$prop.Value
                break
            }
        }
    }

    if ($bps) { return (ConvertTo-Decimal $bps) }
    return $null
}

# Человекочитаемое описание аудиокодека
function Get-CODECDisplay {
    param($Stream)

    $codec = [string]$Stream.codec_name
    $codecProfile = if ($Stream.profile) { [string]$Stream.profile } else { $null }

    switch ($codec) {
        'ac3' { return 'AC-3 [ac3]' }
        'eac3' { return 'E-AC-3 (Dolby Digital Plus) [eac3]' }
        'aac' { return 'AAC [aac]' }
        'mp3' { return 'MP3 [mp3]' }
        'truehd' { return 'TrueHD [truehd]' }
        'dts' {
            if ($codecProfile -and $codecProfile -match 'DTS-HD MA') { return 'DTS-HD MA [dts]' }
            if ($codecProfile -and $codecProfile -match 'DTS-HD') { return 'DTS-HD [dts]' }
            return 'DTS [dts]'
        }
        'flac' { return 'FLAC [flac]' }
        'opus' { return 'Opus [opus]' }
        'vorbis' { return 'Vorbis [vorbis]' }
        default {
            if ($codec -like 'pcm_*') { return ("PCM [{0}]" -f $codec) }
            if ($codecProfile) { return ("{0} ({1})" -f $codec, $codecProfile) }
            return $codec
        }
    }
}

# Человекочитаемое описание кодека субтитров
function Get-SubtitleCodecDisplay {
    param($Stream)

    switch ([string]$Stream.codec_name) {
        'subrip' { return 'SubRip (SRT) [subrip]' }
        'ass' { return 'ASS [ass]' }
        'ssa' { return 'SSA [ssa]' }
        'mov_text' { return 'mov_text [mov_text]' }
        'webvtt' { return 'WebVTT [webvtt]' }
        'hdmv_pgs_subtitle' { return 'PGS/HDMV [hdmv_pgs_subtitle]' }
        'dvd_subtitle' { return 'DVD VobSub [dvd_subtitle]' }
        'dvb_subtitle' { return 'DVB [dvb_subtitle]' }
        default { return [string]$Stream.codec_name }
    }
}

# Формирование списка флагов disposition
function Get-DispositionFlags {
    param($Stream)

    $flags = @()
    if ($Stream.disposition) {
        if ($Stream.disposition.default -eq 1) { $flags += 'default' }
        if ($Stream.disposition.forced -eq 1) { $flags += 'forced' }
        if ($Stream.disposition.comment -eq 1) { $flags += 'comment' }
    }
    return ($flags -join ', ')
}

# Определение битности видео из пиксельного формата
function Get-BitDepth {
    param($Video)

    $raw = 0
    if ($Video.bits_per_raw_sample -and [int]::TryParse([string]$Video.bits_per_raw_sample, [ref]$raw) -and $raw -gt 0) {
        return $raw
    }

    $pix = [string]$Video.pix_fmt
    if ($pix -match '(\d{2})(?:le|be)$') {
        $bits = [int]$Matches[1]
        if ($bits -eq 10 -or $bits -eq 12 -or $bits -eq 16) { return $bits }
    }
    return 8
}

# Определение цветовой субдискретизации видео
function Get-ChromaFormat {
    param($PixFmt)

    $pix = [string]$PixFmt
    if ($pix -match '420') { return '4:2:0' }
    if ($pix -match '422') { return '4:2:2' }
    if ($pix -match '444') { return '4:4:4' }
    if ($pix -match '^gray') { return 'gray' }
    return '—'
}

# Расшифровка цветовых primaries
function Get-ColorPrimariesText {
    param($Value)

    switch ([string]$Value) {
        'bt709' { return 'BT.709' }
        'bt2020' { return 'BT.2020' }
        'smpte432' { return 'DCI-P3' }
        'smpte431' { return 'DCI-P3 (D65)' }
        'bt470bg' { return 'BT.601 PAL' }
        'smpte170m' { return 'BT.601 NTSC' }
        '' { return $null }
        default { return [string]$Value }
    }
}

# Расшифровка transfer characteristics
function Get-ColorTransferText {
    param($Value)

    switch ([string]$Value) {
        'smpte2084' { return 'PQ (HDR10)' }
        'arib-std-b67' { return 'HLG' }
        'bt709' { return 'BT.709 (SDR)' }
        '' { return $null }
        default { return [string]$Value }
    }
}

# Расшифровка цветового пространства
function Get-ColorSpaceText {
    param($Value)

    switch ([string]$Value) {
        'bt2020nc' { return 'BT.2020-ncl' }
        'bt2020c' { return 'BT.2020-c' }
        'bt709' { return 'BT.709' }
        '' { return $null }
        default { return [string]$Value }
    }
}

# Сборка текстового описания цвета и HDR
function Get-ColorText {
    param($Video)

    $parts = @()
    $prim = Get-ColorPrimariesText $Video.color_primaries
    $trc = Get-ColorTransferText $Video.color_transfer
    $space = Get-ColorSpaceText $Video.color_space

    if ($prim) { $parts += $prim }
    if ($trc) { $parts += $trc }
    if ($space) { $parts += $space }

    if ($Video.color_range) {
        switch ([string]$Video.color_range) {
            'tv' { $parts += 'ограниченный диапазон' }
            'pc' { $parts += 'полный диапазон' }
            default { $parts += ([string]$Video.color_range) }
        }
    }

    if ($parts.Count -eq 0) { return '—' }
    return ($parts -join ' / ')
}

# Форматирование метаданных HDR10: mastering display и MaxCLL/MaxFALL
function Get-HdrMetadataText {
    param($Video)

    $parts = @()
    $sideData = @($Video.side_data_list)

    $mastering = $sideData | Where-Object { $_ -and $_.side_data_type -match 'Mastering display metadata' } | Select-Object -First 1
    if ($mastering) {
        $segments = @()
        $maxLum = ConvertTo-Decimal $mastering.max_luminance
        $minLum = ConvertTo-Decimal $mastering.min_luminance
        if ($null -ne $maxLum) { $segments += ('макс. {0} нит' -f (Format-Number $maxLum '0.##')) }
        if ($null -ne $minLum) { $segments += ('мин. {0} нит' -f (Format-Number $minLum '0.####')) }
        if ($segments.Count -gt 0) {
            $parts += ('Mastering display: ' + ($segments -join ', '))
        }
    }

    $cll = $sideData | Where-Object { $_ -and $_.side_data_type -match 'Content light level metadata' } | Select-Object -First 1
    if ($cll) {
        $maxContent = ConvertTo-Decimal $cll.max_content
        $maxAverage = ConvertTo-Decimal $cll.max_average
        if ($null -ne $maxContent -or $null -ne $maxAverage) {
            $parts += ('MaxCLL / MaxFALL: {0} / {1}' -f (Format-Number $maxContent '0'), (Format-Number $maxAverage '0'))
        }
    }

    if ($parts.Count -eq 0) { return '—' }
    return ($parts -join '; ')
}

# Расшифровка compatibility ID профиля Dolby Vision
function Get-DvCompatText {
    param($Compat)

    if ($null -eq $Compat) { return '—' }
    switch ([int]$Compat) {
        0 { return '0 (нет HDR10 fallback)' }
        1 { return '1 (HDR10)' }
        2 { return '2 (SDR)' }
        4 { return '4 (HLG)' }
        default { return [string]$Compat }
    }
}

# Текстовая подпись состояния DOVI configuration record
function Get-DvConfigText {
    param($Info)

    if (-not $Info.HasDv) { return '—' }
    if (-not $Info.HasConfigRecord) { return 'нет' }
    if ($Info.ConfigValid) { return 'да' }
    return 'некорректен'
}

# Вердикт совместимости с LG с учётом контейнера, тега и DOVI config
function Get-LgVideoVerdict {
    param($DvInfo)

    $kind = ''
    if ($DvInfo.PSObject.Properties['ContainerKind'] -and $DvInfo.ContainerKind) {
        $kind = [string]$DvInfo.ContainerKind
    }
    $tag = ''
    if ($DvInfo.PSObject.Properties['CodecTag'] -and $DvInfo.CodecTag) {
        $tag = [string]$DvInfo.CodecTag
    }
    $hasConfig = ($DvInfo.PSObject.Properties['HasConfigRecord'] -and [bool]$DvInfo.HasConfigRecord)
    $configValid = ($DvInfo.PSObject.Properties['ConfigValid'] -and [bool]$DvInfo.ConfigValid)
    $incomplete = ($DvInfo.PSObject.Properties['CheckIncomplete'] -and [bool]$DvInfo.CheckIncomplete)
    $detectionStatus = ''
    if ($DvInfo.PSObject.Properties['DetectionStatus'] -and $DvInfo.DetectionStatus) {
        $detectionStatus = [string]$DvInfo.DetectionStatus
    } elseif ($DvInfo.HasDv) {
        $detectionStatus = 'found'
    } elseif ($incomplete) {
        $detectionStatus = 'timeout'
    } else {
        $detectionStatus = 'not_found'
    }

    $supportedText = Get-LgSupportedDvProfilesText

    if (-not $DvInfo.HasDv) {
        switch ($detectionStatus) {
            'disabled' {
                return 'Dolby Vision не проверен — проверка RPU через dovi_tool отключена (-NoDoviTool); наличие DV не подтверждено и не исключено'
            }
            'tool_missing' {
                return 'Dolby Vision не проверен — dovi_tool не найден; наличие DV не подтверждено и не исключено'
            }
            'timeout' {
                return 'Dolby Vision не подтверждён — проверка RPU через dovi_tool прервана по таймауту'
            }
            'error' {
                return 'Dolby Vision не определён — ошибка проверки RPU через dovi_tool; наличие DV не подтверждено и не исключено'
            }
            'unknown' {
                return 'Dolby Vision не проверен — наличие DV не подтверждено и не исключено'
            }
        }
        return 'без Dolby Vision — обычный remux в MP4 (HDR10/SDR)'
    }
    if ($null -eq $DvInfo.Profile) {
        if ($kind -eq 'MKV') {
            return ("Dolby Vision обнаружен, но профиль не определён — проверьте RPU через dovi_tool; поддерживаемые LG профили: {0}" -f $supportedText)
        }
        if ($tag -and -not $hasConfig) {
            return ("Dolby Vision: тег '{0}' есть, но DOVI configuration record и профиль отсутствуют — требуется корректный remux в MP4; поддерживаемые LG профили: {1}" -f $tag, $supportedText)
        }
        return ("Dolby Vision обнаружен, но профиль не определён — проверьте DOVI configuration record; поддерживаемые LG профили: {0}" -f $supportedText)
    }

    switch ([int]$DvInfo.Profile) {
        7 {
            return 'НЕ поддерживается напрямую — требуется конвертация Profile 7 → 8.1 (dovi_tool) и remux в MP4 (тег dvh1/dvhe)'
        }
        5 {
            return Get-LgRemuxVerdict -DvInfo $DvInfo -Kind $kind -Tag $tag -HasConfig $hasConfig -ConfigValid $configValid
        }
        8 {
            return Get-LgRemuxVerdict -DvInfo $DvInfo -Kind $kind -Tag $tag -HasConfig $hasConfig -ConfigValid $configValid
        }
        default {
            $label = if ($DvInfo.PSObject.Properties['ProfileLabel'] -and $DvInfo.ProfileLabel) {
                [string]$DvInfo.ProfileLabel
            } else {
                [string]$DvInfo.Profile
            }
            return ('Profile {0} не поддерживается LG как Dolby Vision — поддерживаемые LG профили: {1}; рекомендуется использовать исходник с Profile 5 или 8.x либо выполнить преобразование профиля' -f $label, $supportedText)
        }
    }
}

# Вердикт для Profile 5/8: MKV требует remux, MP4 проверяет тег и конфигурацию
function Get-LgRemuxVerdict {
    param($DvInfo, [string]$Kind, [string]$Tag, [bool]$HasConfig, [bool]$ConfigValid)

    $label = $DvInfo.ProfileLabel
    if ($Kind -eq 'MKV') {
        return ('MKV: требуется remux в MP4 — Profile {0} поддерживается LG (тег dvh1/dvhe и DOVI config)' -f $label)
    }

    if ($Kind -eq 'MP4' -or $Kind -eq 'MOV') {
        $issues = @()
        if (-not $HasConfig) {
            $issues += 'нет DOVI configuration record'
        } elseif (-not $ConfigValid) {
            $issues += 'некорректный DOVI configuration record'
        }
        if (-not (Test-DvCodecTag $Tag)) {
            $tagText = if ($Tag) { $Tag } else { '—' }
            $issues += ("тег '{0}' не подходит (нужен dvh1 или dvhe)" -f $tagText)
        }

        if ($issues.Count -gt 0) {
            return ('Profile {0} есть, но {1} — требуется remux в MP4 с тегом dvh1/dvhe и -strict unofficial' -f `
                $label, ($issues -join '; '))
        }
        return ('OK — {0} с тегом {1} и корректным DOVI config (Profile {2} поддерживается LG)' -f `
            $Kind, $Tag, $label)
    }

    return ('Profile {0} поддерживается LG — требуется MP4 с тегом dvh1/dvhe и DOVI config' -f $label)
}

# Отображаемое название контейнера
function Get-ContainerDisplay {
    param($FormatName)

    $name = [string]$FormatName
    if ($name -like 'matroska*') { return 'Matroska (MKV)' }
    if ($name -like '*mp4*') { return 'MP4' }
    if ($name -like 'mov*') { return 'MOV' }
    if ($name) { return $name }
    return '—'
}

# Тег видеокодека без служебного значения [0]
function Get-CodecTag {
    param($Stream)

    $tag = [string]$Stream.codec_tag_string
    if (-not $tag -or $tag -match '^\[0\]') { return '—' }
    return $tag
}

# Сбор полной информации о файле через ffprobe и dovi_tool
function Get-FileInspection {
    param(
        [string]$FilePath,
        [bool]$NoDoviTool = $false,
        [int]$DoviTimeoutSeconds = 10
    )

    $item = Get-Item -LiteralPath $FilePath
    $probe = Get-MediaProbe -File $FilePath -FfprobePath $script:Ffprobe

    # Видео и Dolby Vision
    $videoStreams = @($probe.streams | Where-Object {
        $_.codec_type -eq 'video' -and -not ($_.disposition -and $_.disposition.attached_pic -eq 1)
    })

    $video = $videoStreams | Select-Object -First 1
    if (-not $video) { throw 'В файле нет видеопотока.' }

    $fmt = $probe.format
    $containerKind = Get-ContainerKind -FormatName ([string]$fmt.format_name) -File $FilePath
    $dvInfo = Get-DvInfo -Video $video -File $FilePath `
        -FormatName ([string]$fmt.format_name) -ContainerKind $containerKind `
        -NoDoviTool $NoDoviTool -DoviTimeoutSeconds $DoviTimeoutSeconds `
        -DoviToolPath $script:DoviTool

    # Параметры основного видеопотока
    $videoInfo = [pscustomobject]@{
        Index        = [int]$video.index
        Codec        = [string]$video.codec_name
        CodecTag     = Get-CodecTag $video
        Width        = $video.width
        Height       = $video.height
        Fps          = Format-Fps $video
        BitDepth     = Get-BitDepth $video
        Chroma       = Get-ChromaFormat $video.pix_fmt
        PixFmt       = [string]$video.pix_fmt
        CodecProfile = if ($video.profile) { [string]$video.profile } else { $null }
        Color        = Get-ColorText $video
        Hdr10        = Get-HdrMetadataText $video
    }

    # Аудиодорожки
    $audioInfos = @()
    $audioOrdinal = 0
    foreach ($stream in @($probe.streams | Where-Object { $_.codec_type -eq 'audio' })) {
        $codec = [string]$stream.codec_name
        $compatible = @('ac3', 'eac3', 'aac', 'mp3') -contains $codec
        $lgAction = if ($compatible) {
            'LG: OK — будет скопирована как есть'
        } else {
            ('LG: не совместимо ({0}) — будет перекодирована в E-AC-3 5.1' -f $codec)
        }

        $audioInfos += [pscustomobject]@{
            Index       = [int]$stream.index
            AudioIndex  = $audioOrdinal
            Language    = Get-TagValue $stream @('language')
            Title       = Get-TagValue $stream @('title', 'description')
            Codec       = $codec
            Format      = Get-CODECDisplay $stream
            Channels    = Format-Channels $stream
            SampleRate  = Format-SampleRate $stream.sample_rate
            Bitrate     = Format-Bitrate (Get-StreamBitrate $stream)
            Flags       = Get-DispositionFlags $stream
            Compatible  = $compatible
            LgAction    = $lgAction
        }
        $audioOrdinal++
    }

    # Субтитры
    $subInfos = @()
    $subOrdinal = 0
    foreach ($stream in @($probe.streams | Where-Object { $_.codec_type -eq 'subtitle' })) {
        $codec = [string]$stream.codec_name
        $compatible = @('subrip', 'ass', 'ssa', 'mov_text', 'webvtt') -contains $codec
        $mp4Action = if ($compatible) {
            'MP4: OK — может быть встроена как mov_text'
        } else {
            ('MP4: НЕ поддерживается ({0}) — только внешний SRT' -f $codec)
        }

        $subInfos += [pscustomobject]@{
            Index      = [int]$stream.index
            SubIndex   = $subOrdinal
            Language   = Get-TagValue $stream @('language')
            Title      = Get-TagValue $stream @('title', 'description')
            Codec      = $codec
            Format     = Get-SubtitleCodecDisplay $stream
            Flags      = Get-DispositionFlags $stream
            Compatible = $compatible
            Mp4Action  = $mp4Action
        }
        $subOrdinal++
    }

    # Вложения, главы и общие метаданные контейнера
    $attachmentStreams = @($probe.streams | Where-Object { $_.codec_type -eq 'attachment' })
    $attachmentNames = @()
    foreach ($att in $attachmentStreams) {
        $name = Get-TagValue $att @('filename', 'title')
        if (-not $name) { $name = [string]$att.codec_name }
        if ($name) { $attachmentNames += $name }
    }

    $chapterCount = 0
    if ($probe.chapters) { $chapterCount = @($probe.chapters).Count }

    $sizeBytes = ConvertTo-Decimal $fmt.size
    if ($null -eq $sizeBytes -or $sizeBytes -le 0) { $sizeBytes = $item.Length }

    $durationSeconds = ConvertTo-Decimal $fmt.duration
    $bitrateBps = ConvertTo-Decimal $fmt.bit_rate
    $title = Get-TagValue $fmt @('title')

    # Предупреждения о совместимости
    $warnings = @()
    if ($dvInfo.HasDv) {
        if ($null -eq $dvInfo.Profile) {
            $warnings += ('профиль Dolby Vision не определён — поддерживаемые LG профили: {0}; проверьте файл через dovi_tool или DOVI configuration record' -f (Get-LgSupportedDvProfilesText))
        } elseif ($dvInfo.Profile -eq 7) {
            $warnings += 'требуется P7 → P8.1'
        } elseif ($dvInfo.Profile -ne 5 -and $dvInfo.Profile -ne 8) {
            $profileLabel = if ($dvInfo.ProfileLabel) { [string]$dvInfo.ProfileLabel } else { [string]$dvInfo.Profile }
            $warnings += ('профиль DV {0} не поддерживается LG — поддерживаемые LG профили: {1}; рекомендуется использовать исходник с Profile 5 или 8.x' -f $profileLabel, (Get-LgSupportedDvProfilesText))
        }
        if ($videoInfo.Codec -ne 'hevc') {
            $warnings += ('Dolby Vision в неподдерживаемом кодеке {0}' -f $videoInfo.Codec)
        }
        if ($containerKind -eq 'MKV') {
            $warnings += 'Dolby Vision в MKV: для LG требуется remux в MP4'
        }
        if ($containerKind -eq 'MP4' -or $containerKind -eq 'MOV') {
            if (-not (Test-DvCodecTag ([string]$dvInfo.CodecTag))) {
                $tagText = if ($dvInfo.CodecTag) { [string]$dvInfo.CodecTag } else { '—' }
                $warnings += ("тег видео '{0}' не подходит для Dolby Vision в MP4 (нужен dvh1 или dvhe)" -f $tagText)
            }
            if (-not $dvInfo.HasConfigRecord) {
                $warnings += 'отсутствует DOVI configuration record'
            } elseif (-not $dvInfo.ConfigValid) {
                $warnings += 'некорректный DOVI configuration record'
            }
        }
    } elseif ($dvInfo.CheckIncomplete) {
        $detectionStatus = ''
        if ($dvInfo.PSObject.Properties['DetectionStatus'] -and $dvInfo.DetectionStatus) {
            $detectionStatus = [string]$dvInfo.DetectionStatus
        }
        switch ($detectionStatus) {
            'disabled' {
                $warnings += 'наличие Dolby Vision не проверено: проверка через dovi_tool отключена (-NoDoviTool)'
            }
            'tool_missing' {
                $warnings += 'наличие Dolby Vision не проверено: dovi_tool не найден'
            }
            'error' {
                $errorDetail = ''
                if ($dvInfo.PSObject.Properties['ErrorText'] -and $dvInfo.ErrorText) {
                    $errorDetail = [string]$dvInfo.ErrorText
                }
                if ($errorDetail) {
                    $warnings += ('наличие Dolby Vision не определено: ошибка dovi_tool ({0})' -f $errorDetail)
                } else {
                    $warnings += 'наличие Dolby Vision не определено: ошибка dovi_tool'
                }
            }
            default {
                $warnings += 'проверка RPU через dovi_tool прервана по таймауту — наличие Dolby Vision не подтверждено'
            }
        }
    }

    $incompatibleAudio = @($audioInfos | Where-Object { -not $_.Compatible })
    if ($incompatibleAudio.Count -gt 0) {
        $warnings += ('аудиодорожек к перекодированию: {0}' -f $incompatibleAudio.Count)
    }
    if ($audioInfos.Count -eq 0) {
        $warnings += 'нет аудиодорожек'
    }

    $unsupportedSubs = @($subInfos | Where-Object { -not $_.Compatible })
    if ($unsupportedSubs.Count -gt 0) {
        $warnings += ('субтитров не для MP4: {0}' -f $unsupportedSubs.Count)
    }

    # Возврат полной структуры результата инспекции
    return [pscustomobject]@{
        Path                  = $FilePath
        Container             = Get-ContainerDisplay $fmt.format_name
        FormatName            = [string]$fmt.format_name
        SizeBytes             = $sizeBytes
        Size                  = Format-Size $sizeBytes
        DurationSeconds       = $durationSeconds
        Duration              = Format-Duration $durationSeconds
        BitrateBps            = $bitrateBps
        Bitrate               = Format-Bitrate $bitrateBps
        Title                 = $title
        Video                 = $videoInfo
        VideoStreamCount      = $videoStreams.Count
        DolbyVision           = $dvInfo
        LgVerdict             = Get-LgVideoVerdict $dvInfo
        Audios                = @($audioInfos)
        Subtitles             = @($subInfos)
        Chapters              = $chapterCount
        Attachments           = @($attachmentNames)
        Warnings              = @($warnings)
        NeedsP7Conversion     = ($dvInfo.HasDv -and $dvInfo.Profile -eq 7)
        HasIncompatibleAudio  = ($incompatibleAudio.Count -gt 0)
        HasUnsupportedSubs    = ($unsupportedSubs.Count -gt 0)
    }
}

# Форматирование названия дорожки
function Format-TrackTitle {
    param($Title)

    if (-not $Title) { return '—' }
    return ('"' + [string]$Title + '"')
}

# Форматирование булева флага дорожки
function Format-FlagValue {
    param($Value)

    if ($null -eq $Value) { return '—' }
    if ([int]$Value -eq 1) { return 'да' }
    return 'нет'
}

# Текстовый отчёт по файлу
function Show-FileInspection {
    param($Info)

    Write-Host ("Файл: {0}" -f $Info.Path)
    Write-Host ("Контейнер: {0} | Размер: {1} | Длительность: {2} | Общий битрейт: {3}" -f `
        $Info.Container, $Info.Size, $Info.Duration, $Info.Bitrate)
    if ($Info.Title) { Write-Host ("Название: {0}" -f $Info.Title) }
    Write-Host ''

    # Видео и Dolby Vision
    $v = $Info.Video
    Write-Host 'ВИДЕО'
    $videoLine = "  ID {0} | {1} | тег: {2} | {3}x{4} | {5} fps | {6} бит | {7}" -f `
        $v.Index, $v.Codec, $v.CodecTag, $v.Width, $v.Height, $v.Fps, $v.BitDepth, $v.Chroma
    Write-Host $videoLine
    if ($v.CodecProfile) { Write-Host ("  Профиль кодека: {0}" -f $v.CodecProfile) }
    Write-Host ("  Цвет: {0}" -f $v.Color)
    Write-Host ''

    $dv = $Info.DolbyVision
    if ($dv.HasDv) {
        Write-Host '  Dolby Vision: ДА'
        Write-Host ("    Profile:      {0}" -f $dv.ProfileLabel)
        if ($null -ne $dv.Level) { Write-Host ("    Level:        {0}" -f $dv.Level) }
        if ($null -ne $dv.BlPresent -or $null -ne $dv.ElPresent -or $null -ne $dv.RpuPresent) {
            Write-Host ("    Флаги:        BL: {0}, EL: {1}, RPU: {2}" -f `
                (Format-FlagValue $dv.BlPresent), (Format-FlagValue $dv.ElPresent), (Format-FlagValue $dv.RpuPresent))
        }
        Write-Host ("    BL compat:    {0}" -f (Get-DvCompatText $dv.BlCompat))
        Write-Host ("    DOVI config:  {0}" -f (Get-DvConfigText $dv))
        Write-Host ("    Источник:     {0}" -f $dv.Source)
    } elseif ($dv.PSObject.Properties['CheckIncomplete'] -and [bool]$dv.CheckIncomplete) {
        Write-Host '  Dolby Vision: НЕ ПРОВЕРЕНО'
        Write-Host ("    Причина:      {0}" -f $dv.Source)
        if ($dv.PSObject.Properties['DetectionStatus'] -and $dv.DetectionStatus) {
            Write-Host ("    Статус:       {0}" -f $dv.DetectionStatus)
        }
    } else {
        Write-Host '  Dolby Vision: НЕТ'
    }
    Write-Host ("  HDR10: {0}" -f $v.Hdr10)
    Write-Host ("  LG / MP4: {0}" -f $Info.LgVerdict)
    Write-Host ("  Поддерживаемые LG профили: {0}" -f (Get-LgSupportedDvProfilesText))
    Write-Host ''

    # Аудио
    Write-Host ("АУДИО ({0})" -f $Info.Audios.Count)
    if ($Info.Audios.Count -eq 0) {
        Write-Host '  нет'
    } else {
        foreach ($a in $Info.Audios) {
            $lang = if ($a.Language) { $a.Language } else { '—' }
            $titleText = Format-TrackTitle $a.Title
            $flags = if ($a.Flags) { ' | ' + $a.Flags } else { '' }
            Write-Host ("  ID {0} (a:{1}) | {2} | {3} | {4} | {5} | {6} | {7}{8}" -f `
                $a.Index, $a.AudioIndex, $lang, $titleText, $a.Format, $a.Channels, $a.SampleRate, $a.Bitrate, $flags)
            Write-Host ("              {0}" -f $a.LgAction)
            Write-Host ''
        }
    }
    if ($Info.Audios.Count -eq 0) { Write-Host '' }

    # Субтитры
    Write-Host ("СУБТИТРЫ ({0})" -f $Info.Subtitles.Count)
    if ($Info.Subtitles.Count -eq 0) {
        Write-Host '  нет'
    } else {
        foreach ($s in $Info.Subtitles) {
            $lang = if ($s.Language) { $s.Language } else { '—' }
            $titleText = Format-TrackTitle $s.Title
            $flags = if ($s.Flags) { ' | ' + $s.Flags } else { '' }
            Write-Host ("  ID {0} (s:{1}) | {2} | {3} | {4}{5}" -f `
                $s.Index, $s.SubIndex, $lang, $titleText, $s.Format, $flags)
            Write-Host ("              {0}" -f $s.Mp4Action)
            Write-Host ''
        }
    }
    if ($Info.Subtitles.Count -eq 0) { Write-Host '' }

    # Прочее и итог
    Write-Host 'ПРОЧЕЕ'
    $attachText = if ($Info.Attachments.Count -gt 0) {
        ('{0} ({1})' -f $Info.Attachments.Count, ($Info.Attachments -join ', '))
    } else {
        '0'
    }
    Write-Host ("  Главы: {0} | Вложения: {1} | Видеопотоков: {2}" -f `
        $Info.Chapters, $attachText, $Info.VideoStreamCount)
    Write-Host ''

    if ($Info.Warnings.Count -gt 0) {
        Write-Host ("ИТОГ: {0}" -f ($Info.Warnings -join '; '))
    } else {
        Write-Host 'ИТОГ: критичных замечаний нет'
    }
}

# Сводка по нескольким файлам
function Show-Summary {
    param($Results)

    $profile7 = 0
    $profile8 = 0
    $profile5 = 0
    $otherProfile = 0
    $noDv = 0
    $notChecked = 0
    $errors = 0
    $needP7 = 0
    $badAudio = 0
    $badSubs = 0

    # Подсчёт файлов по профилям DV и типам проблем
    foreach ($r in $Results) {
        if ($r.PSObject.Properties['Error']) {
            $errors++
            continue
        }

        if (-not $r.DolbyVision.HasDv -or $null -eq $r.DolbyVision.Profile) {
            if ($r.DolbyVision.HasDv) {
                $otherProfile++
            } elseif ($r.DolbyVision.PSObject.Properties['CheckIncomplete'] -and [bool]$r.DolbyVision.CheckIncomplete) {
                $notChecked++
            } else {
                $noDv++
            }
        } else {
            switch ([int]$r.DolbyVision.Profile) {
                7 { $profile7++ }
                8 { $profile8++ }
                5 { $profile5++ }
                default { $otherProfile++ }
            }
        }

        if ($r.NeedsP7Conversion) { $needP7++ }
        if ($r.HasIncompatibleAudio) { $badAudio++ }
        if ($r.HasUnsupportedSubs) { $badSubs++ }
    }

    # Вывод агрегированной сводки
    Write-Host ("СВОДКА ({0} файл(ов))" -f $Results.Count)
    Write-Host ("  Profile 7: {0} | Profile 8.x: {1} | Profile 5: {2} | другие: {3} | без Dolby Vision: {4} | не проверено: {5} | ошибок: {6}" -f `
        $profile7, $profile8, $profile5, $otherProfile, $noDv, $notChecked, $errors)
    Write-Host ("  Требуют P7 → P8.1: {0}" -f $needP7)
    Write-Host ("  С несовместимым аудио: {0}" -f $badAudio)
    Write-Host ("  С неподдерживаемыми субтитрами: {0}" -f $badSubs)
}

if (-not $isDotSourced) {
# --- main ---

# Собираем входные файлы из путей и папок без дублей
$files = @()
$seenFiles = @{}
$pathErrors = @()
$mediaExtensions = @('.mkv', '.mp4', '.m4v', '.mov')

foreach ($rawPath in $Path) {
    try {
        $item = Get-Item -LiteralPath $rawPath
    } catch {
        $pathErrors += [pscustomobject]@{
            Path  = $rawPath
            Error = $_.Exception.Message
        }
        if (-not $Json) {
            Write-Host ("ОШИБКА: {0}" -f $_.Exception.Message) -ForegroundColor Red
        }
        continue
    }

    if ($item.PSIsContainer) {
        $gciParams = @{
            LiteralPath = $item.FullName
            File        = $true
        }
        if ($Recurse) { $gciParams['Recurse'] = $true }

        $found = @(Get-ChildItem @gciParams | Where-Object {
            $mediaExtensions -contains $_.Extension.ToLowerInvariant()
        } | Sort-Object FullName)

        foreach ($f in $found) {
            $key = $f.FullName.ToLowerInvariant()
            if (-not $seenFiles.ContainsKey($key)) {
                $seenFiles[$key] = $true
                $files += $f
            }
        }
    } else {
        $key = $item.FullName.ToLowerInvariant()
        if (-not $seenFiles.ContainsKey($key)) {
            $seenFiles[$key] = $true
            $files += $item
        }
    }
}

if ($files.Count -eq 0 -and $pathErrors.Count -eq 0) {
    if (-not $Json) { Write-Host 'Файлы для обработки не найдены.' }
    exit 0
}

# Версия скрипта в текстовом выводе
if (-not $Json) {
    Write-Host ("LG Dolby Vision Inspector, версия {0}" -f (Get-ScriptVersion))
    Write-Host ''
}

# Накопление результатов и обработка ошибок по каждому файлу
$results = @()
$failCount = $pathErrors.Count

foreach ($err in $pathErrors) {
    $results += $err
}

# Обрабатываем файлы по одному, ошибки не прерывают обход
for ($i = 0; $i -lt $files.Count; $i++) {
    $file = $files[$i]
    if (-not $Json) {
        Write-Host ("[{0}/{1}] {2}" -f ($i + 1), $files.Count, $file.FullName) -ForegroundColor Cyan
    }

    try {
        $info = Get-FileInspection -FilePath $file.FullName `
            -NoDoviTool ([bool]$NoDoviTool) -DoviTimeoutSeconds $DoviTimeoutSeconds
        $info | Add-Member -NotePropertyName ScriptVersion -NotePropertyValue (Get-ScriptVersion)
        $results += $info
        if (-not $Json) {
            Show-FileInspection -Info $info
            Write-Host ''
        }
    } catch {
        $failCount++
        $errObj = [pscustomobject]@{
            Path  = $file.FullName
            Error = $_.Exception.Message
        }
        $results += $errObj
        if (-not $Json) {
            Write-Host ("  ОШИБКА: {0}" -f $_.Exception.Message) -ForegroundColor Red
            Write-Host ''
        }
    }
}

# Вывод: JSON в UTF-8 или текстовый отчёт
if ($Json) {
    try {
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    } catch {
        # В некоторых хостах без консоли изменить кодировку нельзя
        $null = $_
    }
    Write-Output (ConvertTo-Json -InputObject @($results) -Depth 12)
} else {
    if ($results.Count -gt 1) {
        Show-Summary -Results $results
    } else {
        Write-Host ("Готово: успешно {0}, ошибок {1}." -f ($results.Count - $failCount), $failCount)
    }
}

# Завершение с ошибкой при наличии недоступных или повреждённых файлов
if ($failCount -gt 0) { exit 1 }
}
