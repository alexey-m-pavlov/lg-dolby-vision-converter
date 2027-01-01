<#
.SYNOPSIS
    Конвертирует MKV с Dolby Vision в MP4 для воспроизведения на телевизорах LG.

.DESCRIPTION
    Выполняет lossless-remux видео без перекодирования. Для Dolby Vision Profile 7
    преобразует метаданные в Profile 8.1 через dovi_tool с отбрасыванием enhancement layer.
    Для Profile 5 и 8.x выполняет прямой remux. Профили DV вне 5/7/8 и DV с
    неопределённым профилем не обрабатываются: выводятся ошибка с профилем и
    рекомендацией, выходной файл не создаётся. По умолчанию в MP4 переносятся
    все аудиодорожки: AC3/EAC3/AAC/MP3 копируются, несовместимые (TrueHD, DTS и др.)
    перекодируются в E-AC3 до 5.1. Можно выбрать конкретные дорожки через AudioTracks.
    Все совместимые текстовые субтитры также переносятся по умолчанию; выбор
    доступен через SubtitleTracks и SubtitleLanguages, несовместимые (PGS/HDMV и др.)
    пропускаются с предупреждением. После сборки MP4 результат проверяется через ffprobe
    (видеокодек, тег, DOVI configuration record, профиль, число аудио/субтитров).
    Перед конвертацией Profile 7 проверяется свободное место, очищаются осиротевшие
    временные каталоги .dovi_tmp_* и выводится предупреждение для VFR-источников.
    Перед началом обработки выполняется preflight окружения: версии ffmpeg/ffprobe,
    BSF dovi_rpu, энкодеры eac3/ac3/aac и наличие dovi_tool.
    Поддерживает несколько входных файлов и папок, пакетную обработку и рекурсивный обход.

.PARAMETER Path
    Один или несколько входных MKV-файлов и/или папок с MKV-файлами.
    Не требуется при -SelfCheck.

.PARAMETER OutDir
    Папка для готовых MP4. По умолчанию результаты создаются рядом с исходниками
    с суффиксом _dv.mp4. При указании OutDir для явно переданного файла добавляется
    имя его родительской папки, а для папки сохраняются её корень и структура
    подпапок. Оставшиеся коллизии итоговых путей внутри запуска считаются ошибкой.

.PARAMETER Mode
    Режим обработки:
    Auto     - Profile 7 конвертируется в 8.1, Profile 5/8.x и HDR10 просто remux-ятся;
               профили DV вне 5/7/8 и неопределённый профиль дают ошибку;
    Remux    - всегда только remux без dovi_tool; Profile 7 и неподдерживаемые профили DV — ошибка;
    P7ToP81  - принудительная конвертация Profile 7 в Profile 8.1.

.PARAMETER Audio
    Режим обработки выбранных аудиодорожек: Auto (совместимые копировать, иначе E-AC3),
    Eac3, Ac3, Aac или Copy. При Auto режим определяется отдельно для каждой дорожки.

.PARAMETER AudioTracks
    ID (индексы потоков ffprobe) аудиодорожек, которые нужно включить в MP4.
    По умолчанию включаются все аудиодорожки. Пример: -AudioTracks 1,2,5.

.PARAMETER AudioBitrate
    Битрейт для перекодируемых аудиодорожек (E-AC3, AC3, AAC) в кбит/с.
    По умолчанию 768. Допустимый диапазон 64–1536; для AC3 — не более 640.

.PARAMETER VideoTag
    Тег видеопотока HEVC для Dolby Vision: dvh1 (по умолчанию) или dvhe.

.PARAMETER SubtitleTracks
    ID (индексы потоков ffprobe) субтитров, которые нужно включить в MP4.
    По умолчанию включаются все совместимые текстовые субтитры (SRT/ASS/SSA/WebVTT/mov_text).
    Пример: -SubtitleTracks 4,5. Несовместимые с MP4 форматы при явном выборе дают ошибку.

.PARAMETER SubtitleLanguages
    Фильтр субтитров по языкам (тег language из ffprobe), например rus,eng.
    Применяется к выбранным SubtitleTracks или ко всем совместимым текстовым субтитрам.

.PARAMETER Recurse
    Рекурсивно обходить вложенные папки при обработке каталога.

.PARAMETER Force
    Перезаписывать существующие выходные файлы.

.PARAMETER DryRun
    Вывести планируемые команды ffmpeg и dovi_tool без запуска конвертации и без
    изменений файловой системы: не создавать OutDir и временные каталоги, не удалять
    осиротевшие каталоги .dovi_tmp_*. Явно заданные -LogPath/-LogDir создают лог.

.PARAMETER SkipVerify
    Отключить пост-проверку выходного MP4 через ffprobe.

.PARAMETER TempDir
    Папка для временных HEVC-файлов при конвертации Profile 7.
    По умолчанию используется папка результата. Временные файлы удаляются автоматически.
    Перед извлечением HEVC проверяется, что на диске хватает места под source.hevc и p81.hevc.

.PARAMETER CleanTemp
    Удалить все осиротевшие каталоги .dovi_tmp_* в целевых папках и папках временных
    файлов до начала конвертации, включая свежие. Поиск выполняется рекурсивно, без
    обхода символических ссылок и junction; активные каталоги других запусков
    защищены маркером с PID. Без флага автоматически удаляются только каталоги
    старше 24 часов.

.PARAMETER SelfCheck
    Проверить окружение и вывести таблицу проверок без обработки файлов.

.PARAMETER LogPath
    Путь к файлу лога для текущего запуска. Лог содержит параметры запуска, версии
    инструментов, команды и их вывод, этапы и итог по каждому файлу. Взаимоисключающий
    с -LogDir.

.PARAMETER LogDir
    Папка для лога текущего запуска; имя файла формируется автоматически
    (Convert-DolbyVisionMp4_YYYYMMDD_HHMMSS_PID.log). Взаимоисключающий с -LogPath.

.PARAMETER Quiet
    Минимальный вывод в консоль: только ошибки, предупреждения и итоговая сводка.
    Полный вывод команд и этапов при этом сохраняется в лог, если задан -LogDir/-LogPath.

.PARAMETER Verbose
    Подробный вывод в консоль: команды внешних инструментов, параметры запуска и версии
    инструментов. Использует стандартный общий параметр PowerShell -Verbose.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -SelfCheck

    Выведет таблицу проверок ffmpeg/ffprobe, BSF dovi_rpu, энкодеров
    eac3/ac3/aac, наличия и версии dovi_tool, а также итоговый статус.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv"

    Конвертирует один файл в автоматическом режиме, результат будет создан рядом
    с исходником как movie_dv.mp4.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies" -OutDir "D:\Movies_DV" -Recurse

    Рекурсивно обработает все MKV в папке, сохранит структуру подпапок в Movies_DV
    и встроит все совместимые текстовые субтитры.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -AudioTracks 1,3 -Audio Copy

    Включит в MP4 только аудиодорожки с ID 1 и 3 и скопирует их без перекодирования.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -SubtitleTracks 4,5 -SubtitleLanguages rus,eng

    Включит в MP4 только субтитры с ID 4 и 5, дополнительно отфильтровав их по языкам.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -DryRun

    Покажет команды без фактического запуска ffmpeg и dovi_tool.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\a.mkv","D:\Movies\b.mkv" -OutDir "D:\Movies_DV"

    Обработает несколько файлов за один запуск и сохранит результаты в Movies_DV.

.NOTES
    Требования: Windows PowerShell 5.1+, FFmpeg 9.x (ffmpeg, ffprobe),
    dovi_tool.exe для Profile 7. Скрипт должен быть сохранён в UTF-8 with BOM.
#>

[CmdletBinding()]
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$Path,

    [string]$OutDir,

    [ValidateSet('Auto', 'Remux', 'P7ToP81')]
    [string]$Mode = 'Auto',

    [ValidateSet('Auto', 'Eac3', 'Ac3', 'Aac', 'Copy')]
    [string]$Audio = 'Auto',

    [string[]]$AudioTracks,

    [ValidateRange(64, 1536)]
    [int]$AudioBitrate = 768,

    [ValidateSet('dvh1', 'dvhe')]
    [string]$VideoTag = 'dvh1',

    [string[]]$SubtitleTracks,
    [string[]]$SubtitleLanguages,
    [switch]$Recurse,
    [switch]$Force,
    [switch]$DryRun,
    [switch]$SkipVerify,

    [string]$TempDir,
    [switch]$CleanTemp,
    [switch]$SelfCheck,

    [string]$LogPath,
    [string]$LogDir,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Import-Module -Name (Join-Path $scriptDir 'Common.psm1') -Force

# При dot-source (например, для тестов) внешние инструменты не требуются.
# Отсутствие инструментов не прерывает запуск: его показывает preflight/-SelfCheck.
$isDotSourced = ($MyInvocation.InvocationName -eq '.')
if (-not $isDotSourced) {
    $script:Ffmpeg   = Resolve-Tool 'ffmpeg' -Optional
    $script:Ffprobe  = Resolve-Tool 'ffprobe' -Optional
    $script:DoviTool = Resolve-Tool 'dovi_tool' -Optional
}

# Уровень вывода в консоль: 0 — Quiet, 1 — обычный, 2 — Verbose
$script:UiLevel = 1
if ($PSBoundParameters.ContainsKey('Verbose') -and [bool]$PSBoundParameters['Verbose']) {
    $script:UiLevel = 2
}
if ($Quiet) { $script:UiLevel = 0 }

# Состояние лог-файла текущего запуска
$script:LogFilePath = $null
$script:LogEncoding = New-Object System.Text.UTF8Encoding($true)
# Результат общего preflight для повторного использования при обработке файлов
$script:PreflightResult = $null

# Проверка минимального уровня вывода в консоль
function Test-ConsoleLevel {
    param([int]$Level)

    return ($script:UiLevel -ge $Level)
}

# Запись сообщения в лог-файл с отметкой времени
function Write-LogLine {
    param([string]$Message = '')

    if (-not $script:LogFilePath) { return }

    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    try {
        foreach ($line in ([string]$Message -split "`r?`n")) {
            [IO.File]::AppendAllText($script:LogFilePath, ("[{0}] {1}{2}" -f $stamp, $line, [Environment]::NewLine), $script:LogEncoding)
        }
    } catch {
        Write-Warning ("Не удалось записать в лог '{0}': {1}" -f $script:LogFilePath, $_.Exception.Message)
    }
}

# Инициализация лог-файла по -LogPath или -LogDir
function Initialize-ConverterLog {
    param(
        [string]$LogPath,
        [string]$LogDir
    )

    $script:LogFilePath = $null
    if ($LogPath -and $LogDir) {
        throw 'Нельзя одновременно указывать -LogPath и -LogDir.'
    }

    $target = $null
    if ($LogPath) {
        $target = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LogPath)
        if (Test-Path -LiteralPath $target -PathType Container) {
            throw ("-LogPath указывает на папку: {0}" -f $target)
        }
        $parentDir = Split-Path -Parent $target
        if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
            New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
        }
        [IO.File]::WriteAllText($target, '', $script:LogEncoding)
    } elseif ($LogDir) {
        $dir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LogDir)
        if (Test-Path -LiteralPath $dir -PathType Leaf) {
            throw ("-LogDir указывает на файл: {0}" -f $dir)
        }
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $target = Join-Path $dir ("Convert-DolbyVisionMp4_{0}_{1}.log" -f $stamp, $PID)
        [IO.File]::WriteAllText($target, '', $script:LogEncoding)
    }

    if ($target) { $script:LogFilePath = $target }
    return $script:LogFilePath
}

# Форматирование связанных параметров запуска для лога
function Get-LaunchParametersText {
    param([System.Collections.IDictionary]$BoundParameters)

    $lines = @()
    if ($BoundParameters -and $BoundParameters.Count -gt 0) {
        foreach ($name in @($BoundParameters.Keys | Sort-Object)) {
            $value = $BoundParameters[$name]
            if ($value -is [System.Array]) {
                $formatted = (@($value) | ForEach-Object { [string]$_ }) -join ', '
            } elseif ($value -is [bool]) {
                $formatted = if ($value) { 'вкл.' } else { 'выкл.' }
            } else {
                $formatted = [string]$value
            }
            if ($formatted -eq '') { $formatted = '(пусто)' }
            $lines += ("  -{0}: {1}" -f $name, $formatted)
        }
    } else {
        $lines += '  (нет параметров)'
    }
    return $lines
}

# Формирование строк с версиями инструментов из результата preflight
function Get-ToolVersionLines {
    param($Preflight)

    $lines = @()
    foreach ($name in @('ffmpeg', 'ffprobe', 'dovi_tool')) {
        $check = $null
        if ($Preflight -and $Preflight.Checks) {
            $check = @($Preflight.Checks | Where-Object { $_.Name -eq $name }) | Select-Object -First 1
        }
        if ($check) {
            $lines += ("  {0}: {1} [{2}]" -f $name, $check.Details, $check.Status)
        } else {
            $lines += ("  {0}: не проверено" -f $name)
        }
    }
    return $lines
}

# Вывод информационной строки в консоль с учётом режима -Quiet/-Verbose
function Write-ConsoleLine {
    param(
        [string]$Text,
        [string]$Color = '',
        [int]$MinLevel = 1
    )

    if (-not (Test-ConsoleLevel $MinLevel)) { return }
    if ($Color) {
        Write-Host $Text -ForegroundColor $Color
    } else {
        Write-Host $Text
    }
}

# Вывод этапа обработки в консоль и лог
function Write-Stage {
    param(
        [int]$Step,
        [int]$Total,
        [string]$Name
    )

    $text = ("  Этап {0}/{1}: {2}" -f $Step, $Total, $Name)
    Write-LogLine $text.Trim()
    Write-ConsoleLine -Text $text -Color Cyan -MinLevel 1
}

# Форматирование команды для сообщений об ошибках и DryRun
function Format-CommandLine {
    param([string]$Exe, [string[]]$Arguments)

    return ('"{0}" {1}' -f $Exe, (ConvertTo-ProcessArguments $Arguments))
}

# Разбор первой строки вывода инструмента с номером версии
function Parse-ToolVersion {
    param([string]$Text)

    if (-not $Text) { return $null }
    $firstLine = @($Text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
    if ($firstLine.Count -eq 0) { return $null }

    $line = [string]$firstLine[0]
    if ($line -match '(\d+)\.(\d+)(?:\.(\d+))?') {
        $patch = 0
        if ($Matches.Count -gt 3 -and $Matches[3]) { $patch = [int]$Matches[3] }
        return [pscustomobject]@{
            Text  = $Matches[0]
            Major = [int]$Matches[1]
            Minor = [int]$Matches[2]
            Patch = $patch
        }
    }
    return $null
}

# Проверка наличия имени в построчном списке ffmpeg (-bsfs/-encoders)
function Test-ListContainsName {
    param([string]$Output, [string]$Name)

    if (-not $Output -or -not $Name) { return $false }
    foreach ($line in ($Output -split "`r?`n")) {
        $trimmed = $line.Trim()
        if (-not $trimmed) { continue }
        if ($trimmed -eq $Name) { return $true }
        if (@($trimmed -split '\s+') -contains $Name) { return $true }
    }
    return $false
}

# Создание строки результата preflight-проверки
function New-PreflightCheck {
    param(
        [string]$Name,
        [string]$Status,
        [string]$Details,
        [bool]$Required = $true
    )

    return [pscustomobject]@{
        Name     = $Name
        Status   = $Status
        Details  = $Details
        Required = $Required
    }
}

# Проверка окружения: версии, BSF, энкодеры и dovi_tool
function Get-PreflightResult {
    param(
        [string]$FfmpegPath,
        [string]$FfprobePath,
        [string]$DoviToolPath,
        [int]$MinFfmpegMajor = 9
    )

    $checks = @()
    $ffmpegReady = $false
    $ffmpegNotCheckedReason = 'не проверено: ffmpeg недоступен'

    # FFmpeg: наличие и версия
    if (-not $FfmpegPath) {
        $checks += New-PreflightCheck -Name 'ffmpeg' -Status 'FAIL' `
            -Details 'не найден в PATH и рядом со скриптом' -Required $true
    } else {
        $res = Invoke-Capture -Exe $FfmpegPath -Arguments @('-version')
        $ver = if ($res.ExitCode -eq 0) { Parse-ToolVersion -Text $res.Output } else { $null }
        if (-not $ver) {
            $checks += New-PreflightCheck -Name 'ffmpeg' -Status 'FAIL' `
                -Details ("не удалось определить версию ({0})" -f $FfmpegPath) -Required $true
            $ffmpegNotCheckedReason = 'не проверено: не удалось определить версию ffmpeg'
        } elseif ($ver.Major -lt $MinFfmpegMajor) {
            $checks += New-PreflightCheck -Name 'ffmpeg' -Status 'FAIL' `
                -Details ("версия {0}, требуется {1}.x ({2})" -f $ver.Text, $MinFfmpegMajor, $FfmpegPath) -Required $true
            $ffmpegNotCheckedReason = 'не проверено: версия ffmpeg ниже требуемой'
        } else {
            $checks += New-PreflightCheck -Name 'ffmpeg' -Status 'OK' `
                -Details ("{0} ({1})" -f $ver.Text, $FfmpegPath) -Required $true
            $ffmpegReady = $true
        }
    }

    # FFprobe: наличие и версия
    if (-not $FfprobePath) {
        $checks += New-PreflightCheck -Name 'ffprobe' -Status 'FAIL' `
            -Details 'не найден в PATH и рядом со скриптом' -Required $true
    } else {
        $res = Invoke-Capture -Exe $FfprobePath -Arguments @('-version')
        $ver = if ($res.ExitCode -eq 0) { Parse-ToolVersion -Text $res.Output } else { $null }
        if (-not $ver) {
            $checks += New-PreflightCheck -Name 'ffprobe' -Status 'FAIL' `
                -Details ("не удалось определить версию ({0})" -f $FfprobePath) -Required $true
        } elseif ($ver.Major -lt $MinFfmpegMajor) {
            $checks += New-PreflightCheck -Name 'ffprobe' -Status 'FAIL' `
                -Details ("версия {0}, требуется {1}.x ({2})" -f $ver.Text, $MinFfmpegMajor, $FfprobePath) -Required $true
        } else {
            $checks += New-PreflightCheck -Name 'ffprobe' -Status 'OK' `
                -Details ("{0} ({1})" -f $ver.Text, $FfprobePath) -Required $true
        }
    }

    # Возможности FFmpeg: BSF и аудиоэнкодеры
    $bsfOutput = $null
    $encoderOutput = $null
    if ($ffmpegReady) {
        $bsfRes = Invoke-Capture -Exe $FfmpegPath -Arguments @('-hide_banner', '-bsfs')
        if ($bsfRes.ExitCode -eq 0) { $bsfOutput = $bsfRes.Output }

        $encRes = Invoke-Capture -Exe $FfmpegPath -Arguments @('-hide_banner', '-encoders')
        if ($encRes.ExitCode -eq 0) { $encoderOutput = $encRes.Output }
    }

    # Проверка bitstream-фильтра Dolby Vision в сборке ffmpeg
    $bsfChecks = @(
        @{ Name = 'BSF dovi_rpu'; Missing = 'не найден в сборке FFmpeg (нужен для Dolby Vision в MP4)' }
    )
    foreach ($item in $bsfChecks) {
        $token = $item.Name.Substring(4)
        if (-not $ffmpegReady) {
            $checks += New-PreflightCheck -Name $item.Name -Status 'FAIL' `
                -Details $ffmpegNotCheckedReason -Required $true
        } elseif (Test-ListContainsName -Output $bsfOutput -Name $token) {
            $checks += New-PreflightCheck -Name $item.Name -Status 'OK' -Details 'доступен' -Required $true
        } else {
            $checks += New-PreflightCheck -Name $item.Name -Status 'FAIL' -Details $item.Missing -Required $true
        }
    }

    # Проверка аудиоэнкодеров для перекодирования
    $encoderChecks = @(
        @{ Name = 'Энкодер eac3'; Token = 'eac3'; Missing = 'не найден в сборке FFmpeg (нужен для E-AC3)' },
        @{ Name = 'Энкодер ac3'; Token = 'ac3'; Missing = 'не найден в сборке FFmpeg (нужен для AC-3)' },
        @{ Name = 'Энкодер aac'; Token = 'aac'; Missing = 'не найден в сборке FFmpeg (нужен для AAC)' }
    )
    foreach ($item in $encoderChecks) {
        if (-not $ffmpegReady) {
            $checks += New-PreflightCheck -Name $item.Name -Status 'FAIL' `
                -Details $ffmpegNotCheckedReason -Required $true
        } elseif (Test-ListContainsName -Output $encoderOutput -Name $item.Token) {
            $checks += New-PreflightCheck -Name $item.Name -Status 'OK' -Details 'доступен' -Required $true
        } else {
            $checks += New-PreflightCheck -Name $item.Name -Status 'FAIL' -Details $item.Missing -Required $true
        }
    }

    # dovi_tool нужен только для Profile 7, поэтому его отсутствие — предупреждение
    if (-not $DoviToolPath) {
        $checks += New-PreflightCheck -Name 'dovi_tool' -Status 'WARN' `
            -Details 'не найден (нужен только для Profile 7)' -Required $false
    } else {
        $res = Invoke-Capture -Exe $DoviToolPath -Arguments @('--version')
        $ver = if ($res.ExitCode -eq 0) { Parse-ToolVersion -Text $res.Output } else { $null }
        if (-not $ver) {
            $checks += New-PreflightCheck -Name 'dovi_tool' -Status 'WARN' `
                -Details ("не удалось определить версию ({0})" -f $DoviToolPath) -Required $false
        } else {
            $checks += New-PreflightCheck -Name 'dovi_tool' -Status 'OK' `
                -Details ("{0} ({1})" -f $ver.Text, $DoviToolPath) -Required $false
        }
    }

    # Агрегация статуса, ошибок и предупреждений
    $failures = @($checks | Where-Object { $_.Status -eq 'FAIL' })
    $warnings = @($checks | Where-Object { $_.Status -eq 'WARN' })
    $status = 'OK'
    if ($warnings.Count -gt 0) { $status = 'WARN' }
    if ($failures.Count -gt 0) { $status = 'FAIL' }

    return [pscustomobject]@{
        Status   = $status
        Ok       = ($failures.Count -eq 0)
        Checks   = $checks
        Failures = $failures
        Warnings = $warnings
    }
}

# Вывод таблицы preflight-проверки и итогового статуса
function Show-PreflightResult {
    param($Result)

    $nameWidth = 16
    foreach ($check in $Result.Checks) {
        if ($check.Name.Length -gt $nameWidth) { $nameWidth = $check.Name.Length }
    }
    $nameWidth += 2

    Write-Host ''
    # Таблица компонентов с цветовой подсветкой статуса
    Write-Host 'Проверка окружения:' -ForegroundColor Cyan
    Write-Host ("{0,-$nameWidth} {1,-6} {2}" -f 'Компонент', 'Статус', 'Детали')
    Write-Host ("{0,-$nameWidth} {1,-6} {2}" -f ('-' * $nameWidth), ('-' * 6), ('-' * 6))

    foreach ($check in $Result.Checks) {
        $color = switch ($check.Status) {
            'OK' { 'Green' }
            'WARN' { 'Yellow' }
            default { 'Red' }
        }
        Write-Host ("{0,-$nameWidth} {1,-6} {2}" -f $check.Name, $check.Status, $check.Details) -ForegroundColor $color
    }

    Write-Host ''
    # Итоговая строка по общему статусу
    switch ($Result.Status) {
        'OK' {
            Write-Host 'Итог: OK — все обязательные компоненты доступны.' -ForegroundColor Green
        }
        'WARN' {
            $warnText = ($Result.Warnings | ForEach-Object { $_.Name }) -join ', '
            Write-Host ("Итог: WARN — обязательные компоненты доступны, предупреждения: {0}." -f $warnText) -ForegroundColor Yellow
        }
        default {
            $failText = ($Result.Failures | ForEach-Object { $_.Name }) -join ', '
            Write-Host ("Итог: FAIL — не хватает обязательных компонентов: {0}." -f $failText) -ForegroundColor Red
        }
    }
}

# Вывод строки вывода внешнего инструмента в консоль и лог
function Write-NativeOutputLine {
    param([string]$Line)

    Write-LogLine ("  | " + $Line)
    if (Test-ConsoleLevel 1) {
        Write-Host $Line
    }
}

# Запуск внешней команды с построчным выводом в консоль/лог и проверкой кода возврата
function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments)

    $commandText = Format-CommandLine $Exe $Arguments
    Write-LogLine ("Команда: " + $commandText)
    if (Test-ConsoleLevel 2) {
        Write-Host ("    Команда: " + $commandText) -ForegroundColor DarkGray
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = ConvertTo-ProcessArguments $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $psi.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi

    try {
        try {
            [void]$proc.Start()
        } catch {
            throw ("Не удалось запустить команду: {0}: {1}" -f $commandText, $_.Exception.Message)
        }

        # Читаем stdout и stderr одновременно, чтобы избежать взаимной блокировки
        $outTask = $proc.StandardOutput.ReadLineAsync()
        $errTask = $proc.StandardError.ReadLineAsync()
        # Последние строки stderr сохраняются для текста исключения
        $stderrTail = New-Object System.Collections.Generic.List[string]
        $maxStderrLines = 20

        while ($null -ne $outTask -or $null -ne $errTask) {
            $didWork = $false

            if ($null -ne $outTask -and $outTask.IsCompleted) {
                $line = $null
                try { $line = $outTask.Result } catch { $line = $null }
                if ($null -eq $line) {
                    $outTask = $null
                } else {
                    Write-NativeOutputLine -Line $line
                    $outTask = $proc.StandardOutput.ReadLineAsync()
                }
                $didWork = $true
            }

            if ($null -ne $errTask -and $errTask.IsCompleted) {
                $errLine = $null
                try { $errLine = $errTask.Result } catch { $errLine = $null }
                if ($null -eq $errLine) {
                    $errTask = $null
                } else {
                    Write-NativeOutputLine -Line $errLine
                    [void]$stderrTail.Add([string]$errLine)
                    while ($stderrTail.Count -gt $maxStderrLines) {
                        $stderrTail.RemoveAt(0)
                    }
                    $errTask = $proc.StandardError.ReadLineAsync()
                }
                $didWork = $true
            }

            if (-not $didWork) {
                if ($proc.HasExited -and $null -eq $outTask -and $null -eq $errTask) { break }
                Start-Sleep -Milliseconds 25
            }
        }

        $proc.WaitForExit()
        $code = $proc.ExitCode
    } finally {
        try { $proc.Dispose() } catch { $null = $_ }
    }

    if ($code -ne 0) {
        Write-LogLine ("Команда завершилась с кодом {0}: {1}" -f $code, $commandText)
        $message = "Команда завершилась с кодом {0}: {1}" -f $code, $commandText
        if ($stderrTail.Count -gt 0) {
            $message += ("`nПоследние строки stderr:`n" + ($stderrTail -join "`n"))
        }
        if ($script:LogFilePath) {
            $message += ("`nПолный вывод в логе: {0}" -f $script:LogFilePath)
        }
        throw $message
    }
}

# Разбор и валидация списка ID дорожек из аргументов
function Get-TrackIdList {
    param(
        [string[]]$Values,
        [string]$InvalidIdTemplate,
        [string]$EmptyMessage
    )

    $ids = @()
    foreach ($raw in $Values) {
        foreach ($token in ($raw -split '[,;\s]+')) {
            if (-not $token) { continue }
            $parsedId = 0
            if (-not [int]::TryParse($token, [ref]$parsedId)) {
                throw ($InvalidIdTemplate -f $token)
            }
            if ($ids -notcontains $parsedId) { $ids += $parsedId }
        }
    }

    if ($ids.Count -eq 0) { throw $EmptyMessage }
    return $ids
}

# Человекочитаемое название кодека субтитров
function Get-SubtitleCodecLabel {
    param([string]$Codec)

    switch ($Codec) {
        'hdmv_pgs_subtitle' { return 'PGS/HDMV' }
        'dvd_subtitle' { return 'DVD VobSub' }
        'dvb_subtitle' { return 'DVB' }
        default { return $Codec }
    }
}

# Форматирование размера в GiB/MiB/KiB
function Format-ByteSize {
    param([long]$Bytes)

    if ($Bytes -ge 1GB) {
        return [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:N2} GiB', ($Bytes / 1GB))
    }
    if ($Bytes -ge 1MB) {
        return [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:N2} MiB', ($Bytes / 1MB))
    }
    return [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:N2} KiB', ($Bytes / 1KB))
}

# Определение свободного места на диске для пути
function Get-FreeSpaceBytes {
    param([string]$Path)

    try {
        $resolved = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
    } catch {
        try { $resolved = [IO.Path]::GetFullPath($Path) } catch { return $null }
    }

    $root = [IO.Path]::GetPathRoot($resolved)
    if (-not $root) { return $null }

    try {
        $drive = New-Object System.IO.DriveInfo($root)
        return [int64]$drive.AvailableFreeSpace
    } catch {
        return $null
    }
}

# Проверка достаточности свободного места с понятной ошибкой
function Assert-FreeSpace {
    param(
        [string]$Path,
        [long]$RequiredBytes
    )

    $available = Get-FreeSpaceBytes -Path $Path
    if ($null -eq $available) {
        Write-Warning ("Не удалось определить свободное место для '{0}'; проверка пропущена." -f $Path)
        return
    }

    if ($available -lt $RequiredBytes) {
        throw ("Недостаточно свободного места в '{0}': требуется {1}, доступно {2}." -f `
            $Path, (Format-ByteSize $RequiredBytes), (Format-ByteSize $available))
    }
}

# Признак reparse point (символическая ссылка, junction и т. п.)
function Test-ReparsePoint {
    param([System.IO.FileSystemInfo]$Item)

    if ($null -eq $Item) { return $false }
    return (($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

# Маркер активного временного каталога: PID и время старта владеющего процесса
function Set-TempDirMarker {
    param([string]$Path)

    $startTicks = [System.Diagnostics.Process]::GetCurrentProcess().StartTime.ToUniversalTime().Ticks
    $content = ("{0} {1}" -f $PID, $startTicks)
    Set-Content -LiteralPath (Join-Path $Path '.dovi_active') -Value $content -Encoding ASCII -ErrorAction Stop
}

# Проверка, что временный каталог принадлежит ещё работающему процессу
function Test-ActiveTempDir {
    param([string]$Path)

    $marker = Join-Path $Path '.dovi_active'
    if (-not (Test-Path -LiteralPath $marker -PathType Leaf)) { return $false }

    try {
        $text = (Get-Content -LiteralPath $marker -Raw -ErrorAction Stop)
    } catch {
        return $false
    }
    if (-not $text) { return $false }

    $parts = @(([string]$text).Trim() -split '\s+')
    if ($parts.Count -lt 2) { return $false }

    $ownerProcessId = 0
    $ownerStartTicks = [long]0
    if (-not [int]::TryParse($parts[0], [ref]$ownerProcessId) -or $ownerProcessId -le 0) { return $false }
    if (-not [long]::TryParse($parts[1], [ref]$ownerStartTicks) -or $ownerStartTicks -le 0) { return $false }

    try {
        $owner = Get-Process -Id $ownerProcessId -ErrorAction Stop
    } catch {
        return $false
    }

    try {
        # PID мог быть переиспользован другим процессом: сверяем время старта
        $actualTicks = $owner.StartTime.ToUniversalTime().Ticks
        return ($actualTicks -eq $ownerStartTicks)
    } catch {
        # Процесс ещё жив, но его время старта недоступно — не рискуем удалять
        return $true
    }
}

# Очистка осиротевших временных каталогов .dovi_tmp_* (рекурсивно, без reparse points)
function Remove-OrphanedTempDirs {
    param(
        [string[]]$Roots,
        [int]$MinAgeHours = 24,
        [switch]$Force
    )

    $removed = 0
    $seen = @{}
    $seenDirs = @{}
    $threshold = (Get-Date).AddHours(-$MinAgeHours)

    foreach ($root in $Roots) {
        if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { continue }

        $resolvedRoot = (Resolve-Path -LiteralPath $root).ProviderPath
        $key = $resolvedRoot.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true

        $stack = New-Object System.Collections.Stack
        $stack.Push((Get-Item -LiteralPath $resolvedRoot -Force))
        $dirs = New-Object System.Collections.ArrayList

        # Обходим дерево вручную, чтобы не заходить в символические ссылки и junction
        while ($stack.Count -gt 0) {
            $current = $stack.Pop()
            try {
                $children = @(Get-ChildItem -LiteralPath $current.FullName -Directory -Force -ErrorAction Stop)
            } catch {
                continue
            }

            foreach ($child in $children) {
                if (Test-ReparsePoint -Item $child) { continue }
                if ($child.Name -like '.dovi_tmp_*') {
                    [void]$dirs.Add($child)
                    continue
                }
                $stack.Push($child)
            }
        }

        foreach ($dir in $dirs) {
            $dirKey = $dir.FullName.ToLowerInvariant()
            if ($seenDirs.ContainsKey($dirKey)) { continue }
            $seenDirs[$dirKey] = $true

            if (Test-ActiveTempDir -Path $dir.FullName) { continue }
            if (-not $Force -and $dir.LastWriteTime -gt $threshold) { continue }
            try {
                Remove-Item -LiteralPath $dir.FullName -Recurse -Force -ErrorAction Stop
                $removed++
            } catch {
                Write-Warning ("Не удалось удалить временный каталог '{0}': {1}" -f `
                    $dir.FullName, $_.Exception.Message)
            }
        }
    }

    return $removed
}

# Разбор частоты кадров в виде дроби или числа
function Parse-FrameRate {
    param([string]$Value)

    if (-not $Value) { return 0 }
    $parts = $Value.Trim() -split '/'
    if ($parts.Count -ne 2) {
        $number = 0.0
        if ([double]::TryParse($parts[0], [Globalization.NumberStyles]::Float,
                [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
            return $number
        }
        return 0
    }

    $num = 0.0
    $den = 0.0
    $okNum = [double]::TryParse($parts[0], [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture, [ref]$num)
    $okDen = [double]::TryParse($parts[1], [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture, [ref]$den)
    if (-not $okNum -or -not $okDen -or $den -eq 0) { return 0 }
    return ($num / $den)
}

# Определение VFR-источника по avg_frame_rate и r_frame_rate
function Test-VfrVideo {
    param($Video)

    # Для VFR ffprobe обычно даёт разные avg_frame_rate и r_frame_rate.
    $avg = Parse-FrameRate ([string]$Video.avg_frame_rate)
    $r = Parse-FrameRate ([string]$Video.r_frame_rate)
    if ($avg -le 0 -or $r -le 0) { return $false }
    return (([Math]::Abs($avg - $r) / $r) -gt 0.005)
}

# Текст профиля Dolby Vision для сводки и сообщений об ошибках
function Get-DvProfileText {
    param($DvInfo, [bool]$CheckIncomplete = $false, [string]$DetectionStatus = '')

    if ($DvInfo -and $DvInfo.HasDv) {
        if ($null -eq $DvInfo.Profile) { return 'не определён' }
        if ($DvInfo.PSObject.Properties['ProfileLabel'] -and $DvInfo.ProfileLabel) {
            return "Profile $($DvInfo.ProfileLabel)"
        }
        return "Profile $($DvInfo.Profile)"
    }
    if ($CheckIncomplete) { return "не проверено ($DetectionStatus)" }
    return 'нет'
}

# Проверка, что профиль Dolby Vision поддерживается LG и допустим в выбранном режиме
function Assert-LgDvProfileSupported {
    param($DvInfo, [string]$Mode = '')

    if ($null -eq $DvInfo -or -not $DvInfo.HasDv) { return }

    $support = Get-DvProfileSupport -DvProfile $DvInfo.Profile
    if ($support.Status -eq 'supported' -or $support.Status -eq 'convert') {
        # Profile 7 требует преобразования в 8.1, поэтому в режиме Remux отклоняется сразу
        if ($Mode -eq 'Remux' -and $support.RequiresConversion) {
            throw 'Режим Remux не поддерживает Dolby Vision Profile 7: без преобразования в Profile 8.1 файл не будет воспроизводиться на LG как Dolby Vision. Используйте -Mode Auto или -Mode P7ToP81.'
        }
        return
    }

    $supportedText = Get-LgSupportedDvProfilesText

    # Неопределённый профиль DV требует ручной диагностики перед обработкой
    if ($support.Status -eq 'unknown') {
        throw ("Dolby Vision обнаружен, но профиль не определён; поддерживаемые LG профили: {0}. Рекомендация: проверьте файл через Get-DolbyVisionInfo.ps1 или dovi_tool и повторите обработку." -f $supportedText)
    }

    $label = if ($DvInfo.PSObject.Properties['ProfileLabel'] -and $DvInfo.ProfileLabel) {
        [string]$DvInfo.ProfileLabel
    } else {
        [string]$DvInfo.Profile
    }
    throw ("Dolby Vision Profile {0} не поддерживается LG; поддерживаемые LG профили: {1}. Рекомендация: используйте исходник с Profile 5 или 8.x либо выполните преобразование профиля отдельными инструментами и повторите обработку." -f $label, $supportedText)
}

# Проверка требований режима к профилю DV и наличия dovi_tool до любых побочных действий
function Assert-ModeRequirements {
    param(
        $DvInfo,
        [string]$Mode,
        [string]$DoviToolPath,
        [string]$ProfileText = ''
    )

    if (-not $ProfileText) {
        $ProfileText = Get-DvProfileText -DvInfo $DvInfo
    }

    Assert-LgDvProfileSupported -DvInfo $DvInfo -Mode $Mode

    $hasDv = ($null -ne $DvInfo) -and [bool]$DvInfo.HasDv
    $dvProfile = if ($hasDv) { $DvInfo.Profile } else { $null }

    if ($Mode -eq 'P7ToP81' -and (-not $hasDv -or $dvProfile -ne 7)) {
        throw "Режим P7ToP81 требует Dolby Vision Profile 7, обнаружен: $ProfileText."
    }

    # Преобразование P7 -> P8.1 невозможно без dovi_tool
    $willConvert = $hasDv -and ($dvProfile -eq 7) -and ($Mode -eq 'Auto' -or $Mode -eq 'P7ToP81')
    if ($willConvert -and -not $DoviToolPath) {
        throw 'Для преобразования Dolby Vision Profile 7 в Profile 8.1 нужен dovi_tool.exe: положите его рядом со скриптом или добавьте в PATH.'
    }

    return $willConvert
}

# Проверка совместимости битрейта аудио с выбранным кодеком
function Assert-AudioSettings {
    param(
        [string]$Audio,
        [int]$AudioBitrate
    )

    if ($Audio -eq 'Ac3' -and $AudioBitrate -gt 640) {
        throw ("Битрейт {0} кбит/с не поддерживается кодеком AC3: допустимо не более 640 кбит/с. Укажите -AudioBitrate от 64 до 640 или выберите -Audio Eac3." -f $AudioBitrate)
    }
}

# Пост-проверка выходного MP4 по данным ffprobe
function Test-OutputResult {
    param(
        [string]$File,
        $SourceVideo,
        [bool]$ExpectDv,
        [bool]$ExpectP7Converted,
        [string]$ExpectedVideoTag,
        [int]$ExpectedAudioCount,
        [int]$ExpectedSubtitleCount
    )

    # Пост-проверка выходного MP4 по данным ffprobe
    $probe = Get-MediaProbe -File $File -FfprobePath $script:Ffprobe
    $problems = @()

    $outVideo = @($probe.streams | Where-Object {
        $_.codec_type -eq 'video' -and -not ($_.disposition -and $_.disposition.attached_pic -eq 1)
    }) | Select-Object -First 1

    if (-not $outVideo) {
        $problems += 'в выходном файле нет видеопотока'
        return [pscustomobject]@{
            Ok       = $false
            Problems = $problems
            Summary  = ''
        }
    }

    # Проверка видеокодека
    $outCodec = [string]$outVideo.codec_name
    $expectedCodec = [string]$SourceVideo.codec_name
    if ($expectedCodec -eq 'hevc') {
        if ($outCodec -ne 'hevc') {
            $problems += ("видеокодек '{0}', ожидался 'hevc'" -f $outCodec)
        }
    } elseif ($outCodec -ne $expectedCodec) {
        $problems += ("видеокодек '{0}', ожидался '{1}'" -f $outCodec, $expectedCodec)
    }

    $outTag = [string]$outVideo.codec_tag_string
    $outProfile = $null
    $doviSide = @($outVideo.side_data_list | Where-Object {
        $_ -and ($_.side_data_type -match 'DOVI' -or ($_.PSObject.Properties.Name -contains 'dv_profile'))
    }) | Select-Object -First 1

    if ($doviSide -and $null -ne $doviSide.dv_profile) {
        $outProfile = [int]$doviSide.dv_profile
    }

    # Проверка тега видео и записи DOVI configuration record
    if ($ExpectDv) {
        if (@('dvh1', 'dvhe') -notcontains $outTag) {
            $problems += ("тег видеопотока '{0}', ожидался 'dvh1' или 'dvhe'" -f $outTag)
        } elseif ($ExpectedVideoTag -and $outTag -ne $ExpectedVideoTag) {
            $problems += ("тег видеопотока '{0}', ожидался '{1}'" -f $outTag, $ExpectedVideoTag)
        }

        if (-not $doviSide) {
            $problems += 'отсутствует DOVI configuration record'
        } else {
            if ($null -eq $outProfile) {
                $problems += 'в DOVI configuration record отсутствует dv_profile'
            }
            if ($ExpectP7Converted -and $outProfile -ne 8) {
                $outProfileText = if ($null -eq $outProfile) { 'не определён' } else { [string]$outProfile }
                $problems += ("профиль Dolby Vision {0}, ожидался 8" -f $outProfileText)
            } elseif (-not $ExpectP7Converted -and $null -ne $outProfile) {
                $outSupport = Get-DvProfileSupport -DvProfile $outProfile
                if ($outSupport.Status -ne 'supported') {
                    $problems += ("профиль Dolby Vision {0} не поддерживается LG, ожидался 5 или 8.x" -f $outProfile)
                }
            }
        }
    }

    # Проверка количества аудио- и субтитровых дорожек
    $audioCount = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
    if ($audioCount -ne $ExpectedAudioCount) {
        $problems += ("аудиодорожек {0}, ожидалось {1}" -f $audioCount, $ExpectedAudioCount)
    }

    $subtitleCount = @($probe.streams | Where-Object { $_.codec_type -eq 'subtitle' }).Count
    if ($subtitleCount -ne $ExpectedSubtitleCount) {
        $problems += ("субтитров {0}, ожидалось {1}" -f $subtitleCount, $ExpectedSubtitleCount)
    }

    # Формирование итогового результата проверки
    $summaryParts = @(("видео {0}" -f $outCodec))
    if ($outTag) { $summaryParts += ("тег {0}" -f $outTag) }
    if ($ExpectDv) {
        if ($doviSide) {
            $outProfileText = if ($null -eq $outProfile) { '?' } else { [string]$outProfile }
            $summaryParts += ("DOVI profile {0}" -f $outProfileText)
        } else {
            $summaryParts += 'DOVI record отсутствует'
        }
    }
    $summaryParts += ("аудио {0}/{1}" -f $audioCount, $ExpectedAudioCount)
    $summaryParts += ("субтитров {0}/{1}" -f $subtitleCount, $ExpectedSubtitleCount)

    return [pscustomobject]@{
        Ok       = ($problems.Count -eq 0)
        Problems = $problems
        Summary  = ($summaryParts -join '; ')
    }
}

# Вычисление итогового пути MP4 с сохранением папки-источника в OutDir
function Get-ConversionOutputPath {
    param(
        [System.IO.FileInfo]$File,
        [string]$InputRoot,
        [string]$OutDir
    )

    if (-not $OutDir) {
        return (Join-Path $File.DirectoryName ($File.BaseName + '_dv.mp4'))
    }

    # Для папки сохраняем её корень и вложенную структуру, для файла — родительскую папку
    $sourceFolder = if ($InputRoot) {
        Split-Path -Leaf $InputRoot
    } else {
        $File.Directory.Name
    }

    $destDir = Join-Path $OutDir $sourceFolder
    if ($InputRoot) {
        $rel = $File.FullName.Substring($InputRoot.Length).TrimStart([char[]]@('\', '/'))
        $relDir = Split-Path -Parent $rel
        if ($relDir) { $destDir = Join-Path $destDir $relDir }
    }

    return (Join-Path $destDir ($File.BaseName + '_dv.mp4'))
}

# Поиск коллизий итоговых путей в пределах одного запуска
function Get-OutputPathCollisionErrors {
    param([object[]]$Entries)

    $groups = @{}
    foreach ($entry in @($Entries)) {
        if (-not $entry -or -not $entry.OutputPath) { continue }
        $key = [IO.Path]::GetFullPath($entry.OutputPath).ToLowerInvariant()
        if (-not $groups.ContainsKey($key)) {
            $groups[$key] = New-Object System.Collections.ArrayList
        }
        [void]$groups[$key].Add($entry)
    }

    $collisions = @()
    foreach ($key in @($groups.Keys | Sort-Object)) {
        $items = @($groups[$key])
        if ($items.Count -le 1) { continue }

        $outputPath = [string]$items[0].OutputPath
        $files = @($items | ForEach-Object { [string]$_.File.FullName })
        $message = ("Конфликт итоговых путей: несколько файлов претендуют на '{0}': {1}." -f `
            $outputPath, ($files -join ', '))
        $collisions += [pscustomobject]@{
            OutputPath = $outputPath
            Files      = $files
            Message    = $message
        }
    }

    return $collisions
}

# Конвертация одного MKV в MP4 с выбором дорожек и проверкой
function Convert-OneFile {
    param(
        [System.IO.FileInfo]$File,
        [string]$InputRoot,
        [string]$OutputPath
    )

    # Читаем метаданные и выбираем основной видеопоток
    $probe = Get-MediaProbe -File $File.FullName -FfprobePath $script:Ffprobe

    $video = @($probe.streams | Where-Object {
        $_.codec_type -eq 'video' -and -not ($_.disposition -and $_.disposition.attached_pic -eq 1)
    }) | Select-Object -First 1

    if (-not $video) { throw 'В файле нет видеопотока.' }

    # Определяем профиль Dolby Vision и сразу отсекаем неподдерживаемые LG профили
    $formatName = if ($probe.format) { [string]$probe.format.format_name } else { '' }
    $dvInfo = Get-DvInfo -Video $video -File $File.FullName `
        -FormatName $formatName -DoviToolPath $script:DoviTool
    $dvProfile = $dvInfo.Profile

    # Неполная проверка DV не позволяет считать файл гарантированно не-DV
    $dvDetectionStatus = 'not_found'
    if ($dvInfo.PSObject.Properties['DetectionStatus'] -and $dvInfo.DetectionStatus) {
        $dvDetectionStatus = [string]$dvInfo.DetectionStatus
    } elseif ($dvInfo.PSObject.Properties['CheckIncomplete'] -and [bool]$dvInfo.CheckIncomplete) {
        $dvDetectionStatus = 'unknown'
    } elseif ($dvInfo.HasDv) {
        $dvDetectionStatus = 'found'
    }
    $dvCheckIncomplete = ($dvInfo.PSObject.Properties['CheckIncomplete'] -and [bool]$dvInfo.CheckIncomplete)

    # Требования режима проверяем до пропуска существующего файла и создания каталогов
    $profText = Get-DvProfileText -DvInfo $dvInfo -CheckIncomplete $dvCheckIncomplete -DetectionStatus $dvDetectionStatus
    $willConvert = Assert-ModeRequirements -DvInfo $dvInfo -Mode $Mode `
        -DoviToolPath $script:DoviTool -ProfileText $profText

    if (-not $dvInfo.HasDv -and $dvCheckIncomplete) {
        $dvErrorDetail = ''
        if ($dvInfo.PSObject.Properties['ErrorText'] -and $dvInfo.ErrorText) {
            $dvErrorDetail = [string]$dvInfo.ErrorText
        }
        $dvCheckMessage = switch ($dvDetectionStatus) {
            'disabled' { 'Наличие Dolby Vision не проверено: проверка через dovi_tool отключена; файл обрабатывается как обычный HEVC.' }
            'tool_missing' { 'Наличие Dolby Vision не проверено: dovi_tool не найден; файл обрабатывается как обычный HEVC.' }
            'timeout' { 'Наличие Dolby Vision не проверено: проверка RPU через dovi_tool прервана по таймауту; файл обрабатывается как обычный HEVC.' }
            'error' {
                if ($dvErrorDetail) {
                    ('Наличие Dolby Vision не определено: ошибка dovi_tool ({0}); файл обрабатывается как обычный HEVC.' -f $dvErrorDetail)
                } else {
                    'Наличие Dolby Vision не определено: ошибка dovi_tool; файл обрабатывается как обычный HEVC.'
                }
            }
            default { 'Наличие Dolby Vision не проверено; файл обрабатывается как обычный HEVC.' }
        }
        Write-LogLine ("Предупреждение: " + $dvCheckMessage)
        Write-Warning $dvCheckMessage
    }

    $audioStreams = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' })

    # Отбор аудиодорожек по ID (по умолчанию все)
    if ($AudioTracks -and $AudioTracks.Count -gt 0) {
        $trackIds = @(Get-TrackIdList -Values $AudioTracks `
            -InvalidIdTemplate 'Некорректный ID аудиодорожки: {0}' `
            -EmptyMessage 'Не указаны ID аудиодорожек для AudioTracks.')

        $selected = @()
        foreach ($trackId in $trackIds) {
            $found = $audioStreams | Where-Object { [int]$_.index -eq $trackId } | Select-Object -First 1
            if (-not $found) {
                $avail = if ($audioStreams.Count -gt 0) {
                    ($audioStreams | ForEach-Object { [string]$_.index }) -join ', '
                } else {
                    'нет'
                }
                throw "Аудиодорожка с ID $trackId не найдена. Доступные ID: $avail."
            }
            $selected += $found
        }
        $audioStreams = $selected
    }

    # Субтитры: совместимые текстовые переносим, остальные (PGS/HDMV и др.) пропускаем
    $textSubtitleCodecs = @('subrip', 'ass', 'ssa', 'mov_text', 'webvtt')
    $allSubtitleStreams = @($probe.streams | Where-Object { $_.codec_type -eq 'subtitle' })
    $compatibleSubtitleStreams = @($allSubtitleStreams | Where-Object {
        $textSubtitleCodecs -contains $_.codec_name
    })
    $unsupportedSubtitleStreams = @($allSubtitleStreams | Where-Object {
        $textSubtitleCodecs -notcontains $_.codec_name
    })

    $availableSubtitleIds = if ($allSubtitleStreams.Count -gt 0) {
        ($allSubtitleStreams | ForEach-Object {
            "ID $($_.index) ($(Get-SubtitleCodecLabel ([string]$_.codec_name)))"
        }) -join ', '
    } else {
        'нет'
    }

    # Явный выбор субтитров по ID
    if ($SubtitleTracks -and $SubtitleTracks.Count -gt 0) {
        $subtitleTrackIds = @(Get-TrackIdList -Values $SubtitleTracks `
            -InvalidIdTemplate 'Некорректный ID субтитра: {0}' `
            -EmptyMessage 'Не указаны ID субтитров для SubtitleTracks.')

        $subtitleStreams = @()
        foreach ($subtitleTrackId in $subtitleTrackIds) {
            $found = $allSubtitleStreams | Where-Object { [int]$_.index -eq $subtitleTrackId } | Select-Object -First 1
            if (-not $found) {
                throw "Субтитр с ID $subtitleTrackId не найден. Доступные ID субтитров: $availableSubtitleIds."
            }
            if ($textSubtitleCodecs -notcontains $found.codec_name) {
                $label = Get-SubtitleCodecLabel ([string]$found.codec_name)
                $compatibleIds = if ($compatibleSubtitleStreams.Count -gt 0) {
                    ($compatibleSubtitleStreams | ForEach-Object { [string]$_.index }) -join ', '
                } else {
                    'нет'
                }
                throw "Субтитр с ID $subtitleTrackId ($label) не поддерживается в MP4. Доступные для встраивания ID: $compatibleIds."
            }
            $subtitleStreams += $found
        }
    } else {
        $subtitleStreams = $compatibleSubtitleStreams
    }

    # Фильтр субтитров по языкам
    if ($SubtitleLanguages -and $SubtitleLanguages.Count -gt 0) {
        $languageFilter = @()
        foreach ($raw in $SubtitleLanguages) {
            foreach ($token in ($raw -split '[,;\s]+')) {
                if (-not $token) { continue }
                $lang = $token.ToLowerInvariant()
                if ($languageFilter -notcontains $lang) { $languageFilter += $lang }
            }
        }

        if ($languageFilter.Count -eq 0) {
            throw 'Не указаны языки для SubtitleLanguages.'
        }

        $subtitleStreams = @($subtitleStreams | Where-Object {
            $streamLang = if ($_.tags -and $_.tags.language) {
                ([string]$_.tags.language).ToLowerInvariant()
            } else {
                ''
            }
            $languageFilter -contains $streamLang
        })

        if ($subtitleStreams.Count -eq 0) {
            throw ('Совместимые субтитры с указанными языками не найдены: {0}.' -f ($languageFilter -join ', '))
        }
    }

    $unsupportedSubtitleText = if ($unsupportedSubtitleStreams.Count -gt 0) {
        ($unsupportedSubtitleStreams | ForEach-Object {
            "ID $($_.index) ($(Get-SubtitleCodecLabel ([string]$_.codec_name)))"
        }) -join ', '
    } else {
        ''
    }

    # Используем предварительно вычисленный путь результата
    $outFile = if ($OutputPath) {
        $OutputPath
    } else {
        Get-ConversionOutputPath -File $File -InputRoot $InputRoot -OutDir $OutDir
    }

    if ($OutDir -and -not $DryRun) {
        $destDir = Split-Path -Parent $outFile
        if (-not (Test-Path -LiteralPath $destDir)) {
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        }
    }

    if ((Test-Path -LiteralPath $outFile) -and -not $Force) {
        Write-LogLine ("Пропуск: файл уже существует — {0}" -f $outFile)
        Write-ConsoleLine -Text ("  Пропуск (уже есть): $outFile") -Color Yellow -MinLevel 1
        return [pscustomobject]@{
            Status     = 'Skipped'
            OutputFile = $outFile
        }
    }

    # Сводка по выбранным дорожкам
    $audioText = if ($audioStreams.Count -gt 0) {
        ($audioStreams | ForEach-Object {
            "ID $($_.index): $($_.codec_name), $($_.channels) ch"
        }) -join '; '
    } else {
        'нет'
    }
    $subtitleText = if ($subtitleStreams.Count -gt 0) {
        ($subtitleStreams | ForEach-Object {
            $lang = if ($_.tags -and $_.tags.language) { [string]$_.tags.language } else { '?' }
            "ID $($_.index): $($_.codec_name), $lang"
        }) -join '; '
    } else {
        'нет'
    }
    if ($unsupportedSubtitleStreams.Count -gt 0) {
        $subtitleText += '; пропущено: ' + $unsupportedSubtitleText
    }

    $videoSummary = ("  Видео: {0} {1}x{2}, DV: {3}; аудио: {4}; субтитры: {5}" -f `
        $video.codec_name, $video.width, $video.height, $profText, $audioText, $subtitleText)
    Write-LogLine $videoSummary
    Write-ConsoleLine -Text $videoSummary -MinLevel 1

    if ($unsupportedSubtitleStreams.Count -gt 0) {
        $unsupportedMessage = ("Субтитры, несовместимые с MP4, пропущены: {0}." -f $unsupportedSubtitleText)
        Write-LogLine ("Предупреждение: " + $unsupportedMessage)
        Write-Warning $unsupportedMessage
    }

    if ($willConvert) {
        if ($video.codec_name -ne 'hevc') {
            throw 'Конвертация Profile 7 поддерживается только для HEVC.'
        }
        # Используем результат общего preflight вместо повторного вызова ffmpeg -bsfs
        $doviRpuCheck = $null
        if ($script:PreflightResult -and $script:PreflightResult.Checks) {
            $doviRpuCheck = @($script:PreflightResult.Checks | Where-Object { $_.Name -eq 'BSF dovi_rpu' }) | Select-Object -First 1
        }
        if (-not $doviRpuCheck -or $doviRpuCheck.Status -ne 'OK') {
            throw 'В этой сборке FFmpeg нет bitstream-фильтра dovi_rpu. Нужен свежий FFmpeg 9.x.'
        }

        # Raw HEVC и -framerate дают точные таймстемпы для CFR, но не для VFR
        if (Test-VfrVideo -Video $video) {
            $vfrMessage = ("Источник похож на VFR (avg_frame_rate={0}, r_frame_rate={1}): сборка из raw HEVC с -framerate может дать расхождение таймстемпов и рассинхронизацию." -f `
                $video.avg_frame_rate, $video.r_frame_rate)
            Write-LogLine ("Предупреждение: " + $vfrMessage)
            Write-Warning $vfrMessage
        }
    }

    # Нумерация этапов зависит от выбранного сценария обработки
    $stageTotal = 1
    if ($willConvert) { $stageTotal += 2 }
    if (-not $SkipVerify -and -not $DryRun) { $stageTotal += 1 }
    $stageNum = 0

    # Временный каталог и промежуточные HEVC-файлы создаются только для Profile 7
    $tempDirCreated = $null
    # Итоговый MP4 пишется во временный файл рядом с результатом и заменяет его только после проверки
    $tmpOutFile = Join-Path (Split-Path -Parent $outFile) `
        ($File.BaseName + '_dv.' + [guid]::NewGuid().ToString('N') + '.tmp.mp4')

    try {
        $hevcIn  = $null
        $hevcP81 = $null

        if ($willConvert) {
            $tmpBase = if ($TempDir) { $TempDir } else { Split-Path -Parent $outFile }
            $tempDirPath = Join-Path $tmpBase ('.dovi_tmp_' + [guid]::NewGuid().ToString('N'))

            if (-not $DryRun) {
                if (-not (Test-Path -LiteralPath $tmpBase)) {
                    New-Item -ItemType Directory -Path $tmpBase -Force | Out-Null
                }

                # Осиротевшие каталоги от прерванных запусков
                $removedTemp = Remove-OrphanedTempDirs -Roots @($tmpBase) -Force:$CleanTemp
                if ($removedTemp -gt 0) {
                    $removedTempText = ("  Удалено осиротевших временных каталогов: {0}" -f $removedTemp)
                    Write-LogLine $removedTempText.Trim()
                    Write-ConsoleLine -Text $removedTempText -Color Yellow -MinLevel 1
                }

                # source.hevc и p81.hevc вместе занимают до двух размеров исходника
                $requiredBytes = [int64]$File.Length * 2
                Assert-FreeSpace -Path $tmpBase -RequiredBytes $requiredBytes

                $tempDirCreated = $tempDirPath
                New-Item -ItemType Directory -Path $tempDirCreated -Force | Out-Null
                Set-TempDirMarker -Path $tempDirCreated
            }

            $hevcIn  = Join-Path $tempDirPath 'source.hevc'
            $hevcP81 = Join-Path $tempDirPath 'p81.hevc'

            # 1. Извлекаем HEVC из MKV без перекодирования
            $stageNum++
            Write-Stage -Step $stageNum -Total $stageTotal -Name 'Извлечение HEVC'
            $extractArgs = @(
                '-hide_banner', '-y',
                '-i', $File.FullName,
                '-map', ("0:" + $video.index),
                '-an', '-sn', '-dn',
                '-c:v', 'copy',
                '-bsf:v', 'hevc_mp4toannexb',
                '-f', 'hevc',
                $hevcIn
            )

            if ($DryRun) {
                $extractCommand = Format-CommandLine $script:Ffmpeg $extractArgs
                Write-LogLine ("DryRun: " + $extractCommand)
                Write-Host ('  ' + $extractCommand)
            } else {
                Invoke-Native -Exe $script:Ffmpeg -Arguments $extractArgs
            }

            # 2. Profile 7 -> Profile 8.1, EL отбрасываем
            $stageNum++
            Write-Stage -Step $stageNum -Total $stageTotal -Name 'dovi_tool: Profile 7 -> Profile 8.1'
            $doviArgs = @(
                '-m', '2', 'convert', '--discard',
                '-i', $hevcIn,
                '-o', $hevcP81
            )

            if ($DryRun) {
                $doviCommand = Format-CommandLine $script:DoviTool $doviArgs
                Write-LogLine ("DryRun: " + $doviCommand)
                Write-Host ('  ' + $doviCommand)
            } else {
                Invoke-Native -Exe $script:DoviTool -Arguments $doviArgs

                # Удаляем промежуточный source.hevc после dovi_tool для экономии места
                if (Test-Path -LiteralPath $hevcIn) {
                    Remove-Item -LiteralPath $hevcIn -Force -ErrorAction SilentlyContinue
                }
            }
        }

        # 3. Собираем MP4: видео копируем, аудио и субтитры маппим по отдельности
        $stageNum++
        Write-Stage -Step $stageNum -Total $stageTotal -Name 'Сборка MP4'
        $ffArgs = @('-hide_banner', '-y')

        if ($willConvert) {
            $fps = $video.avg_frame_rate
            if (-not $fps -or $fps -eq '0/0' -or $fps -match '^0/') { $fps = $video.r_frame_rate }
            if (-not $fps -or $fps -eq '0/0' -or $fps -match '^0/') { $fps = '24000/1001' }

            $ffArgs += @('-framerate', $fps, '-i', $hevcP81, '-i', $File.FullName)
            $otherInput = '1'
            $videoMap = '0:v:0'
        } else {
            $ffArgs += @('-i', $File.FullName)
            $otherInput = '0'
            $videoMap = ('0:{0}' -f $video.index)
        }

        $ffArgs += @('-map', $videoMap)

        # Аудио: копируем совместимое или перекодируем в выбранный кодек
        if ($audioStreams.Count -gt 0) {
            $audioPos = 0
            foreach ($audioStream in $audioStreams) {
                $ffArgs += @('-map', ('{0}:{1}' -f $otherInput, $audioStream.index))

                $audioAction = $Audio
                if ($Audio -eq 'Auto') {
                    if (@('ac3', 'eac3', 'aac', 'mp3') -contains $audioStream.codec_name) {
                        $audioAction = 'Copy'
                    } else {
                        $audioAction = 'Eac3'
                    }
                }

                if ($audioAction -eq 'Copy') {
                    $ffArgs += @(('-c:a:{0}' -f $audioPos), 'copy')

                    if (@('ac3', 'eac3', 'aac', 'mp3') -notcontains $audioStream.codec_name) {
                        $audioWarning = "Аудио ID $($audioStream.index) ($($audioStream.codec_name)) копируется как есть — LG может его не воспроизвести."
                        Write-LogLine ("Предупреждение: " + $audioWarning)
                        Write-Warning $audioWarning
                    }
                } else {
                    $channels = 2
                    if ($audioStream.channels) { $channels = [Math]::Min([int]$audioStream.channels, 6) }
                    if ($channels -lt 1) { $channels = 2 }

                    switch ($audioAction.ToLower()) {
                        'eac3' {
                            $ffArgs += @(
                                ('-c:a:{0}' -f $audioPos), 'eac3',
                                ('-b:a:{0}' -f $audioPos), ("{0}k" -f $AudioBitrate),
                                ('-ac:a:{0}' -f $audioPos), "$channels"
                            )
                        }
                        'ac3' {
                            $ffArgs += @(
                                ('-c:a:{0}' -f $audioPos), 'ac3',
                                ('-b:a:{0}' -f $audioPos), ("{0}k" -f $AudioBitrate),
                                ('-ac:a:{0}' -f $audioPos), "$channels"
                            )
                        }
                        'aac' {
                            $ffArgs += @(
                                ('-c:a:{0}' -f $audioPos), 'aac',
                                ('-b:a:{0}' -f $audioPos), ("{0}k" -f $AudioBitrate),
                                ('-ac:a:{0}' -f $audioPos), "$channels"
                            )
                        }
                    }
                }

                $audioPos++
            }
        } else {
            $ffArgs += @('-an')
        }

        # Субтитры: переносим как mov_text с сохранением метаданных
        if ($subtitleStreams.Count -gt 0) {
            $subtitlePos = 0
            foreach ($subtitleStream in $subtitleStreams) {
                $ffArgs += @('-map', ('{0}:{1}' -f $otherInput, $subtitleStream.index))

                $subLang = if ($subtitleStream.tags -and $subtitleStream.tags.language) {
                    ([string]$subtitleStream.tags.language).Trim()
                } else {
                    $null
                }
                if ($subLang) {
                    $ffArgs += @(('-metadata:s:s:{0}' -f $subtitlePos), ('language=' + $subLang))
                }

                $subTitle = if ($subtitleStream.tags -and $subtitleStream.tags.title) {
                    ([string]$subtitleStream.tags.title).Trim()
                } elseif ($subtitleStream.tags -and $subtitleStream.tags.description) {
                    ([string]$subtitleStream.tags.description).Trim()
                } else {
                    $null
                }
                if ($subTitle) {
                    # MP4 хранит название дорожки в handler_name; title оставляем для совместимости.
                    $ffArgs += @(
                        ('-metadata:s:s:{0}' -f $subtitlePos), ('title=' + $subTitle),
                        ('-metadata:s:s:{0}' -f $subtitlePos), ('handler_name=' + $subTitle)
                    )
                }

                # FFmpeg при явном -map сохраняет disposition (default/forced) исходного потока.
                $subtitlePos++
            }
            $ffArgs += @('-c:s', 'mov_text')
        }

        # Видео всегда копируем, без перекодирования
        $ffArgs += @('-c:v', 'copy')

        # Выбор видеотега: dvh1/dvhe для Dolby Vision, hvc1 для обычного HEVC
        $isDv = ($null -ne $dvProfile) -or $willConvert
        $outTag = $null

        if ($video.codec_name -eq 'hevc') {
            if ($isDv) {
                $outTag = $VideoTag
            } else {
                # Обычный HEVC без Dolby Vision
                $outTag = 'hvc1'
            }
        }

        if ($outTag) {
            $ffArgs += @('-tag:v', $outTag)
        }

        if ($isDv) {
            # Без этого MP4-муксер не запишет dvcC/dvvC и brand dby1
            $ffArgs += @('-strict', 'unofficial')
        }

        if ($willConvert -or ($isDv -and -not $dvInfo.HasConfigRecord)) {
            # Генерирует DOVI configuration record для raw HEVC и DV без контейнерной записи
            $ffArgs += @('-bsf:v', 'dovi_rpu=compression=none')
        }

        $ffArgs += @(
            '-map_metadata', $otherInput,
            '-map_chapters', $otherInput,
            '-movflags', '+faststart',
            '-max_muxing_queue_size', '4096',
            $tmpOutFile
        )

        if ($DryRun) {
            $ffCommand = Format-CommandLine $script:Ffmpeg $ffArgs
            Write-LogLine ("DryRun: " + $ffCommand)
            Write-Host ('  ' + $ffCommand)
        } else {
            try {
                Invoke-Native -Exe $script:Ffmpeg -Arguments $ffArgs
            } catch {
                if (Test-Path -LiteralPath $tmpOutFile) {
                    Remove-Item -LiteralPath $tmpOutFile -Force -ErrorAction SilentlyContinue
                }
                throw
            }

            if (-not (Test-Path -LiteralPath $tmpOutFile)) {
                throw 'ffmpeg завершился без ошибки, но выходной файл не создан.'
            }

            # Проверяем временный файл и не подменяем итог при критических несоответствиях
            if (-not $SkipVerify) {
                $stageNum++
                Write-Stage -Step $stageNum -Total $stageTotal -Name 'Проверка результата'
                $verify = $null
                try {
                    $verify = Test-OutputResult -File $tmpOutFile -SourceVideo $video `
                        -ExpectDv $isDv `
                        -ExpectP7Converted $willConvert `
                        -ExpectedVideoTag $outTag `
                        -ExpectedAudioCount $audioStreams.Count `
                        -ExpectedSubtitleCount $subtitleStreams.Count
                } catch {
                    if (Test-Path -LiteralPath $tmpOutFile) {
                        Remove-Item -LiteralPath $tmpOutFile -Force -ErrorAction SilentlyContinue
                    }
                    throw ("Проверка выходного файла не пройдена: {0}. Временный файл удалён: {1}" -f $_.Exception.Message, $tmpOutFile)
                }

                if (-not $verify.Ok) {
                    if (Test-Path -LiteralPath $tmpOutFile) {
                        Remove-Item -LiteralPath $tmpOutFile -Force -ErrorAction SilentlyContinue
                    }
                    throw ("Проверка выходного файла не пройдена: {0}. Временный файл удалён: {1}" -f ($verify.Problems -join '; '), $tmpOutFile)
                }

                $verifyText = ("  Проверка: OK ({0})" -f $verify.Summary)
                Write-LogLine $verifyText.Trim()
                Write-ConsoleLine -Text $verifyText -Color Green -MinLevel 1
            } else {
                $skipVerifyText = '  Проверка результата пропущена (-SkipVerify).'
                Write-LogLine $skipVerifyText.Trim()
                Write-ConsoleLine -Text $skipVerifyText -Color Yellow -MinLevel 1
            }

            # Атомарно заменяем итоговый файл проверенным временным на том же томе
            if (Test-Path -LiteralPath $outFile) {
                # [NullString]::Value передаёт именно null, иначе PowerShell подставляет пустую строку
                [System.IO.File]::Replace($tmpOutFile, $outFile, [NullString]::Value)
            } else {
                [System.IO.File]::Move($tmpOutFile, $outFile)
            }
        }
    } finally {
        # Гарантированная очистка временного выходного файла и временного каталога
        if (Test-Path -LiteralPath $tmpOutFile) {
            Remove-Item -LiteralPath $tmpOutFile -Force -ErrorAction SilentlyContinue
        }
        if ($tempDirCreated -and (Test-Path -LiteralPath $tempDirCreated)) {
            Remove-Item -LiteralPath $tempDirCreated -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    if ($DryRun) {
        Write-LogLine ("Результат: DryRun для {0}" -f $File.FullName)
        return [pscustomobject]@{
            Status     = 'DryRun'
            OutputFile = $outFile
        }
    }

    Write-LogLine ("Результат: успешно — {0}" -f $outFile)
    return [pscustomobject]@{
        Status     = 'Converted'
        OutputFile = $outFile
    }
}

# --- main ---

if ($isDotSourced) { return }

# Проверка несовместимых режимов вывода
$verboseRequested = ($PSBoundParameters.ContainsKey('Verbose') -and [bool]$PSBoundParameters['Verbose'])
if ($Quiet -and $verboseRequested) {
    Write-Host 'Ошибка: нельзя одновременно использовать -Quiet и -Verbose.' -ForegroundColor Red
    exit 1
}

# Инициализация логирования до любых проверок, чтобы ошибки тоже попали в лог
try {
    $null = Initialize-ConverterLog -LogPath $LogPath -LogDir $LogDir
} catch {
    Write-Host ("Ошибка: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}

# Заголовок лога с параметрами запуска и окружением
Write-LogLine '=== LG Dolby Vision Converter ==='
Write-LogLine ("Версия скрипта: {0}" -f (Get-ScriptVersion))
Write-LogLine ("Запуск: {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Write-LogLine ("PowerShell: {0}" -f $PSVersionTable.PSVersion.ToString())
Write-LogLine ("Командная строка: {0}" -f [Environment]::CommandLine)
Write-LogLine 'Параметры запуска:'
$launchLines = @(Get-LaunchParametersText -BoundParameters $PSBoundParameters)
foreach ($line in $launchLines) { Write-LogLine $line }

if (Test-ConsoleLevel 2) {
    Write-Host 'Параметры запуска:' -ForegroundColor Cyan
    foreach ($line in $launchLines) { Write-Host $line }
}

# Проверяем допустимость битрейта для выбранного аудиокодека до начала обработки
try {
    Assert-AudioSettings -Audio $Audio -AudioBitrate $AudioBitrate
} catch {
    $audioSettingsMessage = ("Ошибка: {0}" -f $_.Exception.Message)
    Write-LogLine $audioSettingsMessage
    Write-Host $audioSettingsMessage -ForegroundColor Red
    exit 1
}

# SelfCheck: диагностика окружения без обработки файлов
if ($SelfCheck) {
    $preflight = Get-PreflightResult -FfmpegPath $script:Ffmpeg -FfprobePath $script:Ffprobe -DoviToolPath $script:DoviTool
    Write-Host ("Версия скрипта: {0}" -f (Get-ScriptVersion))
    Write-LogLine 'Версии инструментов:'
    foreach ($line in @(Get-ToolVersionLines -Preflight $preflight)) { Write-LogLine $line }
    Show-PreflightResult -Result $preflight
    if (-not $preflight.Ok) {
        Write-LogLine 'SelfCheck: FAIL'
        exit 1
    }
    Write-LogLine 'SelfCheck: OK'
    exit 0
}

if (-not $Path -or @($Path).Count -eq 0) {
    $noPathMessage = 'Ошибка: укажите -Path <файл или папка> или используйте -SelfCheck.'
    Write-LogLine $noPathMessage
    Write-Host $noPathMessage -ForegroundColor Red
    exit 1
}

# Общий preflight до начала обработки файлов
$preflight = Get-PreflightResult -FfmpegPath $script:Ffmpeg -FfprobePath $script:Ffprobe -DoviToolPath $script:DoviTool
$script:PreflightResult = $preflight
$toolLines = @(Get-ToolVersionLines -Preflight $preflight)
Write-LogLine 'Версии инструментов:'
foreach ($line in $toolLines) { Write-LogLine $line }
if (Test-ConsoleLevel 2) {
    Write-Host 'Версии инструментов:' -ForegroundColor Cyan
    foreach ($line in $toolLines) { Write-Host $line }
}
if (-not $preflight.Ok) {
    Show-PreflightResult -Result $preflight
    $preflightFailMessage = 'Ошибка: проверка окружения не пройдена. Исправьте отмеченные компоненты и повторите запуск.'
    Write-LogLine $preflightFailMessage
    Write-Host $preflightFailMessage -ForegroundColor Red
    exit 1
}
foreach ($preflightWarning in $preflight.Warnings) {
    $warningText = ("Проверка окружения: {0} — {1}" -f $preflightWarning.Name, $preflightWarning.Details)
    Write-LogLine ("Предупреждение: " + $warningText)
    Write-Warning $warningText
}

# Сбор входных MKV из всех указанных файлов и папок без дублей
$entries = @()
$seenFiles = @{}
$pathErrors = @()
$cleanupRoots = @()

foreach ($rawPath in @($Path)) {
    try {
        $item = Get-Item -LiteralPath $rawPath
    } catch {
        $pathErrors += [pscustomobject]@{
            Path  = $rawPath
            Error = $_.Exception.Message
        }
        Write-LogLine ("ОШИБКА: {0}" -f $_.Exception.Message)
        Write-Host ("ОШИБКА: {0}" -f $_.Exception.Message) -ForegroundColor Red
        continue
    }

    if ($item.PSIsContainer) {
        $inputRoot = $item.FullName
        $cleanupRoots += $inputRoot

        # Для папки собираем MKV с сохранением её корня для структуры OutDir
        $gciParams = @{
            LiteralPath = $item.FullName
            File        = $true
            Filter      = '*.mkv'
        }
        if ($Recurse) { $gciParams['Recurse'] = $true }

        $found = @(Get-ChildItem @gciParams | Sort-Object FullName)
        foreach ($foundFile in $found) {
            $key = $foundFile.FullName.ToLowerInvariant()
            if (-not $seenFiles.ContainsKey($key)) {
                $seenFiles[$key] = $true
                $entries += [pscustomobject]@{
                    File       = $foundFile
                    InputRoot  = $inputRoot
                    OutputPath = Get-ConversionOutputPath -File $foundFile -InputRoot $inputRoot -OutDir $OutDir
                    Error      = $null
                }
            }
        }
    } else {
        $cleanupRoots += $item.DirectoryName
        $key = $item.FullName.ToLowerInvariant()
        if (-not $seenFiles.ContainsKey($key)) {
            $seenFiles[$key] = $true
            $entries += [pscustomobject]@{
                File       = $item
                InputRoot  = $null
                OutputPath = Get-ConversionOutputPath -File $item -InputRoot $null -OutDir $OutDir
                Error      = $null
            }
        }
    }
}

if ($entries.Count -eq 0 -and $pathErrors.Count -eq 0) {
    Write-LogLine 'Файлы для обработки не найдены.'
    Write-Host 'Файлы для обработки не найдены.'
    exit 0
}

# Убираем осиротевшие временные каталоги в целевых папках при старте (DryRun ничего не удаляет)
if (-not $DryRun) {
    if ($TempDir) { $cleanupRoots += $TempDir }
    if ($OutDir) { $cleanupRoots += $OutDir }
    if ($cleanupRoots.Count -gt 0) {
        $removedAtStart = Remove-OrphanedTempDirs -Roots $cleanupRoots -Force:$CleanTemp
        if ($removedAtStart -gt 0) {
            $cleanupText = ("Удалено осиротевших временных каталогов: {0}." -f $removedAtStart)
            Write-LogLine $cleanupText
            Write-ConsoleLine -Text $cleanupText -Color Yellow -MinLevel 1
        }
    }
}

# Проверяем коллизии итоговых путей до начала обработки
$collisions = @(Get-OutputPathCollisionErrors -Entries $entries)
foreach ($collision in $collisions) {
    foreach ($entry in $entries) {
        if ($entry.OutputPath -eq $collision.OutputPath) {
            $entry.Error = $collision.Message
        }
    }
}

# Пакетная обработка файлов с подсчётом успехов, пропусков и ошибок
$ok = 0
$skipped = 0
$fail = $pathErrors.Count

# Обрабатываем файлы по одному, ошибки не прерывают пакет
for ($i = 0; $i -lt $entries.Count; $i++) {
    $entry = $entries[$i]
    $file = $entry.File
    $fileStart = Get-Date
    $fileHeader = ("[{0}/{1}] {2}" -f ($i + 1), $entries.Count, $file.FullName)
    Write-LogLine ''
    Write-LogLine ("=== Файл $fileHeader ===")
    Write-ConsoleLine -Text $fileHeader -Color Cyan -MinLevel 1

    try {
        if ($entry.Error) { throw $entry.Error }

        $result = Convert-OneFile -File $file -InputRoot $entry.InputRoot -OutputPath $entry.OutputPath
        $elapsed = ((Get-Date) - $fileStart).TotalSeconds
        switch ($result.Status) {
            'Converted' {
                $ok++
                Write-LogLine ("Файл обработан успешно за {0:N1} с." -f $elapsed)
            }
            'Skipped' {
                $skipped++
                Write-LogLine ("Файл пропущен (уже существует) за {0:N1} с." -f $elapsed)
            }
            'DryRun' {
                $skipped++
                Write-LogLine ("Файл пропущен (DryRun) за {0:N1} с." -f $elapsed)
            }
            default {
                throw ("Неизвестный статус обработки файла: {0}" -f $result.Status)
            }
        }
    } catch {
        $fail++
        $elapsed = ((Get-Date) - $fileStart).TotalSeconds
        Write-LogLine ("ОШИБКА: {0} (после {1:N1} с)" -f $_.Exception.Message, $elapsed)
        Write-Host ("  ОШИБКА: {0}" -f $_.Exception.Message) -ForegroundColor Red
    }
}

# Итоговая сводка, путь к логу и код возврата
$summaryText = ("Готово: успешно {0}, пропущено {1}, ошибок {2}." -f $ok, $skipped, $fail)
Write-LogLine $summaryText
Write-Host $summaryText
if ($script:LogFilePath) {
    $logText = ("Лог: {0}" -f $script:LogFilePath)
    Write-LogLine $logText
    if ($fail -gt 0 -or (Test-ConsoleLevel 1)) {
        Write-Host $logText -ForegroundColor DarkGray
    }
}
if ($fail -gt 0) { exit 1 }
