<#
.SYNOPSIS
    Конвертирует MKV с Dolby Vision в MP4 для воспроизведения на телевизорах LG.

.DESCRIPTION
    Выполняет lossless-remux видео без перекодирования. Для Dolby Vision Profile 7
    преобразует метаданные в Profile 8.1 через dovi_tool с отбрасыванием enhancement layer.
    Для Profile 5 и 8.x выполняет прямой remux. По умолчанию в MP4 переносятся
    все аудиодорожки: AC3/EAC3/AAC/MP3 копируются, несовместимые (TrueHD, DTS и др.)
    перекодируются в E-AC3 до 5.1. Можно выбрать конкретные дорожки через AudioTracks.
    Поддерживает пакетную обработку папок и рекурсивный обход.

.PARAMETER Path
    Входной MKV-файл или папка с MKV-файлами. Обязательный параметр.

.PARAMETER OutDir
    Папка для готовых MP4. По умолчанию результаты создаются рядом с исходниками
    с суффиксом _dv.mp4. При обработке папки структура подпапок сохраняется.

.PARAMETER Mode
    Режим обработки:
    Auto     - Profile 7 конвертируется в 8.1, Profile 5/8.x и HDR10 просто remux-ятся;
    Remux    - всегда только remux без dovi_tool;
    P7ToP81  - принудительная конвертация Profile 7 в Profile 8.1.

.PARAMETER Audio
    Режим обработки выбранных аудиодорожек: Auto (совместимые копировать, иначе E-AC3),
    Eac3, Ac3, Aac или Copy. При Auto режим определяется отдельно для каждой дорожки.

.PARAMETER AudioTracks
    ID (индексы потоков ffprobe) аудиодорожек, которые нужно включить в MP4.
    По умолчанию включаются все аудиодорожки. Пример: -AudioTracks 1,2,5.

.PARAMETER AudioBitrate
    Битрейт для E-AC3 в кбит/с. По умолчанию 768.

.PARAMETER VideoTag
    Тег видеопотока HEVC для Dolby Vision: dvh1 (по умолчанию) или dvhe.

.PARAMETER EmbedTextSubs
    Встроить первые текстовые субтитры (SRT/ASS/SSA/WebVTT) в MP4 как mov_text.

.PARAMETER Recurse
    Рекурсивно обходить вложенные папки при обработке каталога.

.PARAMETER Force
    Перезаписывать существующие выходные файлы.

.PARAMETER DryRun
    Вывести планируемые команды ffmpeg и dovi_tool без запуска конвертации.

.PARAMETER TempDir
    Папка для временных HEVC-файлов при конвертации Profile 7.
    По умолчанию используется папка результата. Временные файлы удаляются автоматически.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv"

    Конвертирует один файл в автоматическом режиме, результат будет создан рядом
    с исходником как movie_dv.mp4.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies" -OutDir "D:\Movies_DV" -Recurse -EmbedTextSubs

    Рекурсивно обработает все MKV в папке, сохранит структуру подпапок в Movies_DV
    и встроит первые текстовые субтитры.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -AudioTracks 1,3 -Audio Copy

    Включит в MP4 только аудиодорожки с ID 1 и 3 и скопирует их без перекодирования.

.EXAMPLE
    .\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -DryRun

    Покажет команды без фактического запуска ffmpeg и dovi_tool.

.NOTES
    Требования: Windows PowerShell 5.1+, FFmpeg 9.x (ffmpeg, ffprobe),
    dovi_tool.exe для Profile 7. Скрипт должен быть сохранён в UTF-8 with BOM.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Path,

    [string]$OutDir,

    [ValidateSet('Auto', 'Remux', 'P7ToP81')]
    [string]$Mode = 'Auto',

    [ValidateSet('Auto', 'Eac3', 'Ac3', 'Aac', 'Copy')]
    [string]$Audio = 'Auto',

    [string[]]$AudioTracks,

    [int]$AudioBitrate = 768,

    [ValidateSet('dvh1', 'dvhe')]
    [string]$VideoTag = 'dvh1',

    [switch]$EmbedTextSubs,
    [switch]$Recurse,
    [switch]$Force,
    [switch]$DryRun,

    [string]$TempDir
)

$ErrorActionPreference = 'Stop'

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }

function Resolve-Tool {
    param([string]$Name, [switch]$Optional)

    $local = Join-Path $scriptDir ($Name + '.exe')
    if (Test-Path -LiteralPath $local) { return $local }

    foreach ($candidate in @($Name, ($Name + '.exe'))) {
        $cmd = Get-Command $candidate -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { return $cmd.Source }
    }

    if ($Optional) { return $null }

    throw "Не найден $Name. Установите FFmpeg (ffmpeg + ffprobe) в PATH или положите .exe рядом со скриптом."
}

$script:Ffmpeg   = Resolve-Tool 'ffmpeg'
$script:Ffprobe  = Resolve-Tool 'ffprobe'
$script:DoviTool = Resolve-Tool 'dovi_tool' -Optional

function Format-CommandLine {
    param([string]$Exe, [string[]]$Arguments)

    $parts = foreach ($arg in $Arguments) {
        if ($arg -match '[\s"]') { '"' + ($arg -replace '"', '\"') + '"' } else { $arg }
    }
    return ('"{0}" {1}' -f $Exe, ($parts -join ' '))
}

function Invoke-Capture {
    param([string]$Exe, [string[]]$Arguments)

    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $Exe @Arguments 2>$null
        $code = $LASTEXITCODE
    } catch {
        $output = @()
        $code = -1
    } finally {
        $ErrorActionPreference = $old
    }

    $text = (@($output) | ForEach-Object { [string]$_ }) -join "`n"
    return [pscustomobject]@{ ExitCode = $code; Output = $text }
}

function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments)

    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $Exe @Arguments
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $old
    }

    if ($code -ne 0) {
        throw ("Команда завершилась с кодом {0}: {1}" -f $code, (Format-CommandLine $Exe $Arguments))
    }
}

function Get-MediaProbe {
    param([string]$File)

    $res = Invoke-Capture -Exe $script:Ffprobe -Arguments @(
        '-v', 'error', '-print_format', 'json',
        '-show_streams', '-show_format', '-i', $File
    )

    if ($res.ExitCode -ne 0 -or -not $res.Output) {
        throw "ffprobe не смог прочитать файл: $File`n$($res.Output)"
    }

    return ($res.Output | ConvertFrom-Json)
}

function Get-DvProfile {
    param($Probe, $Video, [string]$File)

    # 1. Основной путь: DOVI configuration record из контейнера
    $side = @($Video.side_data_list | Where-Object {
        $_ -and ($_.side_data_type -match 'DOVI' -or ($_.PSObject.Properties.Name -contains 'dv_profile'))
    })

    if ($side.Count -gt 0 -and $null -ne $side[0].dv_profile) {
        return [int]$side[0].dv_profile
    }

    # 2. Fallback: вытащить первый RPU через dovi_tool
    if ($Video.codec_name -eq 'hevc' -and $script:DoviTool) {
        $rpu = Join-Path ([IO.Path]::GetTempPath()) ('rpu_' + [guid]::NewGuid().ToString('N') + '.bin')
        try {
            $extract = Invoke-Capture -Exe $script:DoviTool -Arguments @(
                'extract-rpu', '-l', '1', '-i', $File, '-o', $rpu
            )

            if ($extract.ExitCode -eq 0 -and (Test-Path -LiteralPath $rpu)) {
                $info = Invoke-Capture -Exe $script:DoviTool -Arguments @('info', '-s', '-i', $rpu)
                if ($info.Output -match 'Profile:\s*(\d+)') {
                    return [int]$Matches[1]
                }
            }
        } finally {
            if (Test-Path -LiteralPath $rpu) {
                Remove-Item -LiteralPath $rpu -Force -ErrorAction SilentlyContinue
            }
        }
    }

    return $null
}

function Test-BsfAvailable {
    param([string]$Name)

    $res = Invoke-Capture -Exe $script:Ffmpeg -Arguments @('-hide_banner', '-bsfs')
    if ($res.ExitCode -ne 0) { return $false }
    return (($res.Output -split "`r?`n") -contains $Name)
}

function Convert-OneFile {
    param([System.IO.FileInfo]$File, [string]$InputRoot)

    $probe = Get-MediaProbe -File $File.FullName

    $video = @($probe.streams | Where-Object {
        $_.codec_type -eq 'video' -and -not ($_.disposition -and $_.disposition.attached_pic -eq 1)
    }) | Select-Object -First 1

    if (-not $video) { throw 'В файле нет видеопотока.' }

    $dvProfile = Get-DvProfile -Probe $probe -Video $video -File $File.FullName

    $audioStreams = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' })

    if ($AudioTracks -and $AudioTracks.Count -gt 0) {
        $trackIds = @()
        foreach ($raw in $AudioTracks) {
            foreach ($token in ($raw -split '[,;\s]+')) {
                if (-not $token) { continue }
                $parsedId = 0
                if (-not [int]::TryParse($token, [ref]$parsedId)) {
                    throw "Некорректный ID аудиодорожки: $token"
                }
                if ($trackIds -notcontains $parsedId) { $trackIds += $parsedId }
            }
        }

        if ($trackIds.Count -eq 0) {
            throw 'Не указаны ID аудиодорожек для AudioTracks.'
        }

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

    $sub = $null
    if ($EmbedTextSubs) {
        $sub = @($probe.streams | Where-Object {
            $_.codec_type -eq 'subtitle' -and
            (@('subrip', 'ass', 'ssa', 'mov_text', 'webvtt') -contains $_.codec_name)
        }) | Select-Object -First 1
    }

    # Формируем путь результата
    if ($OutDir) {
        if ($InputRoot) {
            $rel = $File.FullName.Substring($InputRoot.Length).TrimStart([char[]]@('\', '/'))
            $relDir = Split-Path -Parent $rel
            $destDir = if ($relDir) { Join-Path $OutDir $relDir } else { $OutDir }
        } else {
            $destDir = $OutDir
        }

        if (-not (Test-Path -LiteralPath $destDir)) {
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        }

        $outFile = Join-Path $destDir ($File.BaseName + '_dv.mp4')
    } else {
        $outFile = Join-Path $File.DirectoryName ($File.BaseName + '_dv.mp4')
    }

    if ((Test-Path -LiteralPath $outFile) -and -not $Force) {
        Write-Host "  Пропуск (уже есть): $outFile" -ForegroundColor Yellow
        return
    }

    $profText = if ($null -eq $dvProfile) { 'нет/не определён' } else { "Profile $dvProfile" }
    $audioText = if ($audioStreams.Count -gt 0) {
        ($audioStreams | ForEach-Object {
            "ID $($_.index): $($_.codec_name), $($_.channels) ch"
        }) -join '; '
    } else {
        'нет'
    }

    Write-Host ("  Видео: {0} {1}x{2}, DV: {3}; аудио: {4}" -f `
        $video.codec_name, $video.width, $video.height, $profText, $audioText)

    # Нужна ли конвертация Profile 7 -> 8.1
    $willConvert = $false

    if ($Mode -eq 'P7ToP81') {
        if ($dvProfile -ne 7) {
            throw "Режим P7ToP81 требует Dolby Vision Profile 7, обнаружен: $profText."
        }
        $willConvert = $true
    } elseif ($Mode -eq 'Auto' -and $dvProfile -eq 7) {
        if (-not $script:DoviTool) {
            throw 'Обнаружен Dolby Vision Profile 7, но рядом со скриптом нет dovi_tool.exe (или его нет в PATH).'
        }
        $willConvert = $true
    } elseif ($Mode -eq 'Remux' -and $dvProfile -eq 7) {
        Write-Warning 'Profile 7 без конвертации в 8.1, скорее всего, не будет воспроизводиться на LG как Dolby Vision.'
    }

    if ($willConvert) {
        if ($video.codec_name -ne 'hevc') {
            throw 'Конвертация Profile 7 поддерживается только для HEVC.'
        }
        if (-not (Test-BsfAvailable 'dovi_rpu')) {
            throw 'В этой сборке FFmpeg нет bitstream-фильтра dovi_rpu. Нужен свежий FFmpeg 9.x.'
        }
    }

    $tempDirCreated = $null

    try {
        $hevcIn  = $null
        $hevcP81 = $null

        if ($willConvert) {
            $tmpBase = if ($TempDir) { $TempDir } else { Split-Path -Parent $outFile }

            if (-not (Test-Path -LiteralPath $tmpBase)) {
                New-Item -ItemType Directory -Path $tmpBase -Force | Out-Null
            }

            $tempDirCreated = Join-Path $tmpBase ('.dovi_tmp_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tempDirCreated -Force | Out-Null

            $hevcIn  = Join-Path $tempDirCreated 'source.hevc'
            $hevcP81 = Join-Path $tempDirCreated 'p81.hevc'

            # 1. Извлекаем HEVC из MKV без перекодирования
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
                Write-Host ('  ' + (Format-CommandLine $script:Ffmpeg $extractArgs))
            } else {
                Invoke-Native -Exe $script:Ffmpeg -Arguments $extractArgs
            }

            # 2. Profile 7 -> Profile 8.1, EL отбрасываем
            $doviArgs = @(
                '-m', '2', 'convert', '--discard',
                '-i', $hevcIn,
                '-o', $hevcP81
            )

            if ($DryRun) {
                Write-Host ('  ' + (Format-CommandLine $script:DoviTool $doviArgs))
            } else {
                Invoke-Native -Exe $script:DoviTool -Arguments $doviArgs
            }
        }

        # 3. Собираем MP4
        $ffArgs = @('-hide_banner', '-y')

        if ($willConvert) {
            $fps = $video.avg_frame_rate
            if (-not $fps -or $fps -eq '0/0' -or $fps -match '^0/') { $fps = $video.r_frame_rate }
            if (-not $fps -or $fps -eq '0/0' -or $fps -match '^0/') { $fps = '24000/1001' }

            $ffArgs += @('-framerate', $fps, '-i', $hevcP81, '-i', $File.FullName)
            $videoInput = '0'
            $otherInput = '1'
            $videoMap = '0:v:0'
        } else {
            $ffArgs += @('-i', $File.FullName)
            $videoInput = '0'
            $otherInput = '0'
            $videoMap = ('{0}:{1}' -f $videoInput, $video.index)
        }

        $ffArgs += @('-map', $videoMap)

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
                        Write-Warning "Аудио ID $($audioStream.index) ($($audioStream.codec_name)) копируется как есть — LG может его не воспроизвести."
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
                                ('-b:a:{0}' -f $audioPos), '640k',
                                ('-ac:a:{0}' -f $audioPos), "$channels"
                            )
                        }
                        'aac' {
                            $ffArgs += @(
                                ('-c:a:{0}' -f $audioPos), 'aac',
                                ('-b:a:{0}' -f $audioPos), '384k',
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

        if ($sub) {
            $ffArgs += @(
                '-map', ('{0}:{1}' -f $otherInput, $sub.index),
                '-c:s', 'mov_text'
            )
        }

        # Видео всегда копируем, без перекодирования
        $ffArgs += @('-c:v', 'copy')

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

        if ($willConvert) {
            # Генерирует DOVI configuration record для raw HEVC
            $ffArgs += @('-bsf:v', 'dovi_rpu=compression=none')
        }

        $ffArgs += @(
            '-map_metadata', $otherInput,
            '-map_chapters', $otherInput,
            '-movflags', '+faststart',
            '-max_muxing_queue_size', '4096',
            $outFile
        )

        if ($DryRun) {
            Write-Host ('  ' + (Format-CommandLine $script:Ffmpeg $ffArgs))
        } else {
            try {
                Invoke-Native -Exe $script:Ffmpeg -Arguments $ffArgs
            } catch {
                if (Test-Path -LiteralPath $outFile) {
                    Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
                }
                throw
            }

            if (-not (Test-Path -LiteralPath $outFile)) {
                throw 'ffmpeg завершился без ошибки, но выходной файл не создан.'
            }
        }
    } finally {
        if ($tempDirCreated -and (Test-Path -LiteralPath $tempDirCreated)) {
            Remove-Item -LiteralPath $tempDirCreated -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# --- main ---

$inputItem = Get-Item -LiteralPath $Path
$inputRoot = $null

if ($inputItem.PSIsContainer) {
    $inputRoot = $inputItem.FullName

    $gciParams = @{
        LiteralPath = $inputItem.FullName
        File        = $true
        Filter      = '*.mkv'
    }
    if ($Recurse) { $gciParams['Recurse'] = $true }

    $files = @(Get-ChildItem @gciParams)
} else {
    $files = @($inputItem)
}

if ($files.Count -eq 0) {
    Write-Host 'Файлы для обработки не найдены.'
    exit 0
}

$ok = 0
$fail = 0

for ($i = 0; $i -lt $files.Count; $i++) {
    $file = $files[$i]
    Write-Host ("[{0}/{1}] {2}" -f ($i + 1), $files.Count, $file.FullName) -ForegroundColor Cyan

    try {
        Convert-OneFile -File $file -InputRoot $inputRoot
        $ok++
    } catch {
        $fail++
        Write-Host ("  ОШИБКА: {0}" -f $_.Exception.Message) -ForegroundColor Red
    }
}

Write-Host ("Готово: успешно {0}, ошибок {1}." -f $ok, $fail)
if ($fail -gt 0) { exit 1 }
