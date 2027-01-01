# Тесты вспомогательных функций Convert-DolbyVisionMp4.ps1.
# Запуск: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-ConvertHelpers.ps1

$ErrorActionPreference = 'Stop'

$scriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts\Convert-DolbyVisionMp4.ps1'
. $scriptPath -Path 'unused'

$script:Passed = 0
$script:Failed = 0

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

function Assert-Throws {
    param([scriptblock]$Body, [string]$Pattern, [string]$Message)

    $threw = $false
    $text = ''
    try {
        & $Body
    } catch {
        $threw = $true
        $text = $_.Exception.Message
    }

    if (-not $threw) { throw ("{0}: исключение не возникло" -f $Message) }
    if ($Pattern -and $text -notmatch $Pattern) {
        throw ("{0}: сообщение '{1}' не соответствует шаблону '{2}'" -f $Message, $text, $Pattern)
    }
}

Test-Case 'Get-ScriptVersion возвращает версию SemVer' {
    Assert-True ((Get-ScriptVersion) -match '^\d+\.\d+\.\d+$') 'версия скрипта должна соответствовать SemVer'
}

Test-Case 'Parse-ToolVersion разбирает версии ffmpeg, ffprobe и dovi_tool' {
    $ffmpeg = Parse-ToolVersion ("ffmpeg version 9.1-full_build-www.gyan.dev Copyright (c) 2000-2026`nbuilt with gcc")
    Assert-True ($null -ne $ffmpeg) 'версия ffmpeg должна разбираться'
    Assert-Equal '9.1' $ffmpeg.Text 'текст версии ffmpeg'
    Assert-Equal 9 $ffmpeg.Major 'мажорная версия ffmpeg'
    Assert-Equal 1 $ffmpeg.Minor 'минорная версия ffmpeg'

    $dovi = Parse-ToolVersion "dovi_tool 2.3.5"
    Assert-True ($null -ne $dovi) 'версия dovi_tool должна разбираться'
    Assert-Equal '2.3.5' $dovi.Text 'текст версии dovi_tool'
    Assert-Equal 5 $dovi.Patch 'патч-версия dovi_tool'

    Assert-True ($null -eq (Parse-ToolVersion '')) 'пустой вывод не должен разбираться'
    Assert-True ($null -eq (Parse-ToolVersion 'unknown build')) 'вывод без версии не должен разбираться'
}

Test-Case 'Test-ListContainsName находит BSF и энкодеры в списках FFmpeg' {
    $bsfs = "dovi_rpu`nhevc_metadata"
    Assert-True (Test-ListContainsName -Output $bsfs -Name 'dovi_rpu') 'dovi_rpu должен находиться'
    Assert-True (Test-ListContainsName -Output $bsfs -Name 'hevc_metadata') 'hevc_metadata должен находиться'
    Assert-True (-not (Test-ListContainsName -Output $bsfs -Name 'dovi')) 'частичное совпадение не считается'

    $encoders = " A....D aac                  AAC (Advanced Audio Coding)`n A....D ac3                  ATSC A/52A (AC-3)`n A....D eac3                 ATSC A/52 E-AC-3"
    Assert-True (Test-ListContainsName -Output $encoders -Name 'eac3') 'eac3 должен находиться'
    Assert-True (Test-ListContainsName -Output $encoders -Name 'ac3') 'ac3 должен находиться'
    Assert-True (Test-ListContainsName -Output $encoders -Name 'aac') 'aac должен находиться'
    Assert-True (-not (Test-ListContainsName -Output $encoders -Name 'ac3_mf')) 'отсутствующий энкодер не должен находиться'
}

Test-Case 'Get-PreflightResult отмечает отсутствие обязательных компонентов' {
    $result = Get-PreflightResult -FfmpegPath '' -FfprobePath '' -DoviToolPath ''
    Assert-True (-not $result.Ok) 'при отсутствии ffmpeg preflight не должен проходить'
    Assert-Equal 'FAIL' $result.Status 'итоговый статус при ошибках'
    Assert-Equal 6 $result.Failures.Count 'количество ошибок обязательных компонентов'
    Assert-Equal 1 $result.Warnings.Count 'dovi_tool должен давать предупреждение, а не ошибку'
    Assert-Equal 'dovi_tool' $result.Warnings[0].Name 'предупреждение относится к dovi_tool'
    Assert-Equal 7 $result.Checks.Count 'общее количество строк проверки'
    $checkNames = @($result.Checks | ForEach-Object { $_.Name })
    Assert-True ($checkNames -notcontains 'BSF dovi_split') 'dovi_split не должен проверяться preflight'
    foreach ($name in @('BSF dovi_rpu', 'Энкодер eac3', 'Энкодер ac3', 'Энкодер aac')) {
        $check = @($result.Checks | Where-Object { $_.Name -eq $name })[0]
        Assert-Equal 'FAIL' $check.Status ("{0} должен быть FAIL при отсутствии ffmpeg" -f $name)
        Assert-True ($check.Details -match 'не проверено') ("{0} должен быть помечен как не проверенный" -f $name)
    }
}

Test-Case 'Get-PreflightResult не запускает BSF и энкодеры при устаревшем ffmpeg' {
    $originalCapture = ${function:Invoke-Capture}
    $script:PreflightMockCalls = New-Object System.Collections.Generic.List[string]
    try {
        function Invoke-Capture {
            param([string]$Exe, [string[]]$Arguments)

            $script:PreflightMockCalls.Add(($Exe + ' ' + ($Arguments -join ' ')))
            if ($Exe -like '*ffmpeg*' -and $Arguments -contains '-version') {
                return [pscustomobject]@{ ExitCode = 0; Output = 'ffmpeg version 8.0 Copyright (c)'; StandardError = '' }
            }
            if ($Exe -like '*ffprobe*' -and $Arguments -contains '-version') {
                return [pscustomobject]@{ ExitCode = 0; Output = 'ffprobe version 9.1 Copyright (c)'; StandardError = '' }
            }
            throw ("Неожиданный вызов внешнего инструмента: {0} {1}" -f $Exe, ($Arguments -join ' '))
        }

        $result = Get-PreflightResult -FfmpegPath 'ffmpeg.exe' -FfprobePath 'ffprobe.exe' -DoviToolPath ''
    } finally {
        Set-Item -Path function:Invoke-Capture -Value $originalCapture
        $script:PreflightMockCalls = $null
    }

    Assert-Equal 'FAIL' $result.Status 'устаревший ffmpeg должен давать FAIL'
    Assert-Equal 5 $result.Failures.Count 'ошибки ffmpeg, BSF и трёх энкодеров'
    foreach ($name in @('BSF dovi_rpu', 'Энкодер eac3', 'Энкодер ac3', 'Энкодер aac')) {
        $check = @($result.Checks | Where-Object { $_.Name -eq $name })[0]
        Assert-Equal 'FAIL' $check.Status ("{0} должен быть FAIL при устаревшем ffmpeg" -f $name)
        Assert-True ($check.Details -match 'не проверено: версия ffmpeg ниже требуемой') ("{0} должен явно указывать, что проверка не выполнялась" -f $name)
    }
}

Test-Case 'Get-PreflightResult обходится без dovi_split в сборке FFmpeg' {
    $originalCapture = ${function:Invoke-Capture}
    $script:PreflightMockCalls = New-Object System.Collections.Generic.List[string]
    try {
        function Invoke-Capture {
            param([string]$Exe, [string[]]$Arguments)

            $script:PreflightMockCalls.Add(($Exe + ' ' + ($Arguments -join ' ')))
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
    } finally {
        Set-Item -Path function:Invoke-Capture -Value $originalCapture
        $script:PreflightMockCalls = $null
    }

    Assert-True $result.Ok 'preflight должен проходить без dovi_split'
    Assert-Equal 'OK' $result.Status 'все обязательные компоненты доступны'
    $checkNames = @($result.Checks | ForEach-Object { $_.Name })
    Assert-True ($checkNames -notcontains 'BSF dovi_split') 'dovi_split не должен требоваться'
    Assert-Equal 'OK' (@($result.Checks | Where-Object { $_.Name -eq 'BSF dovi_rpu' })[0]).Status 'dovi_rpu доступен'
}

Test-Case 'Get-DvProfileSupport классифицирует профили Dolby Vision для LG' {
    Assert-Equal 'supported' (Get-DvProfileSupport -DvProfile 5).Status 'Profile 5 поддерживается напрямую'
    Assert-Equal 'supported' (Get-DvProfileSupport -DvProfile 8).Status 'Profile 8.x поддерживается напрямую'
    Assert-Equal 'convert' (Get-DvProfileSupport -DvProfile 7).Status 'Profile 7 требует преобразования'
    Assert-Equal 'unsupported' (Get-DvProfileSupport -DvProfile 4).Status 'Profile 4 не поддерживается'
    Assert-Equal 'unsupported' (Get-DvProfileSupport -DvProfile 6).Status 'Profile 6 не поддерживается'
    Assert-Equal 'unsupported' (Get-DvProfileSupport -DvProfile 9).Status 'Profile 9 не поддерживается'
    Assert-Equal 'unknown' (Get-DvProfileSupport -DvProfile $null).Status 'неопределённый профиль'
    Assert-True ((Get-LgSupportedDvProfilesText) -match 'Profile 5 и 8\.x') 'текст поддерживаемых профилей'
}

Test-Case 'Assert-LgDvProfileSupported отклоняет неподдерживаемые и неизвестные профили DV' {
    $supported5 = [pscustomobject]@{ HasDv = $true; Profile = 5; ProfileLabel = '5' }
    $supported8 = [pscustomobject]@{ HasDv = $true; Profile = 8; ProfileLabel = '8.1' }
    $convert7 = [pscustomobject]@{ HasDv = $true; Profile = 7; ProfileLabel = '7' }
    $noDv = [pscustomobject]@{ HasDv = $false; Profile = $null; ProfileLabel = $null }
    $unsupported = [pscustomobject]@{ HasDv = $true; Profile = 4; ProfileLabel = '4' }
    $unknown = [pscustomobject]@{ HasDv = $true; Profile = $null; ProfileLabel = $null }

    Assert-LgDvProfileSupported -DvInfo $supported5
    Assert-LgDvProfileSupported -DvInfo $supported8
    Assert-LgDvProfileSupported -DvInfo $convert7
    Assert-LgDvProfileSupported -DvInfo $convert7 -Mode 'Auto'
    Assert-LgDvProfileSupported -DvInfo $convert7 -Mode 'P7ToP81'
    Assert-LgDvProfileSupported -DvInfo $noDv

    Assert-Throws -Message 'Profile 7 в режиме Remux' -Pattern 'Remux.*Profile 7.*Auto.*P7ToP81' -Body {
        Assert-LgDvProfileSupported -DvInfo $convert7 -Mode 'Remux'
    }
    Assert-Throws -Message 'неподдерживаемый профиль' -Pattern 'Profile 4 не поддерживается LG.*Profile 5 и 8\.x.*Рекомендация' -Body {
        Assert-LgDvProfileSupported -DvInfo $unsupported
    }
    Assert-Throws -Message 'неопределённый профиль' -Pattern 'профиль не определён.*Profile 5 и 8\.x.*Рекомендация' -Body {
        Assert-LgDvProfileSupported -DvInfo $unknown
    }
}

Test-Case 'Get-DvProfileText и Assert-ModeRequirements проверяют режим, профиль и dovi_tool' {
    $p5 = [pscustomobject]@{ HasDv = $true; Profile = 5; ProfileLabel = '5' }
    $p7 = [pscustomobject]@{ HasDv = $true; Profile = 7; ProfileLabel = '7' }
    $noDv = [pscustomobject]@{ HasDv = $false; Profile = $null; ProfileLabel = $null }
    $incomplete = [pscustomobject]@{ HasDv = $false; Profile = $null; ProfileLabel = $null }

    Assert-Equal 'Profile 7' (Get-DvProfileText -DvInfo $p7) 'текст профиля 7'
    Assert-Equal 'не проверено (tool_missing)' (Get-DvProfileText -DvInfo $incomplete -CheckIncomplete $true -DetectionStatus 'tool_missing') 'текст неполной проверки'
    Assert-Equal 'нет' (Get-DvProfileText -DvInfo $noDv) 'текст отсутствия DV'

    Assert-Equal $true (Assert-ModeRequirements -DvInfo $p7 -Mode 'P7ToP81' -DoviToolPath 'C:\dovi_tool.exe') 'P7ToP81 для Profile 7 с dovi_tool'
    Assert-Equal $true (Assert-ModeRequirements -DvInfo $p7 -Mode 'Auto' -DoviToolPath 'C:\dovi_tool.exe') 'Auto для Profile 7 с dovi_tool'
    Assert-Equal $false (Assert-ModeRequirements -DvInfo $p5 -Mode 'Auto' -DoviToolPath '') 'Auto для Profile 5 без dovi_tool'
    Assert-Equal $false (Assert-ModeRequirements -DvInfo $noDv -Mode 'Auto' -DoviToolPath '') 'Auto без DV'

    Assert-Throws -Message 'P7ToP81 с Profile 5' -Pattern 'P7ToP81.*Profile 7.*Profile 5' -Body {
        Assert-ModeRequirements -DvInfo $p5 -Mode 'P7ToP81' -DoviToolPath 'C:\dovi_tool.exe'
    }
    Assert-Throws -Message 'P7ToP81 без DV' -Pattern 'P7ToP81.*Profile 7.*нет' -Body {
        Assert-ModeRequirements -DvInfo $noDv -Mode 'P7ToP81' -DoviToolPath 'C:\dovi_tool.exe'
    }
    Assert-Throws -Message 'P7ToP81 без dovi_tool' -Pattern 'Profile 7.*dovi_tool' -Body {
        Assert-ModeRequirements -DvInfo $p7 -Mode 'P7ToP81' -DoviToolPath ''
    }
    Assert-Throws -Message 'Auto с Profile 7 без dovi_tool' -Pattern 'Profile 7.*dovi_tool' -Body {
        Assert-ModeRequirements -DvInfo $p7 -Mode 'Auto' -DoviToolPath ''
    }
}

Test-Case 'Assert-AudioSettings отклоняет битрейт выше допустимого для AC3' {
    Assert-AudioSettings -Audio 'Ac3' -AudioBitrate 640
    Assert-AudioSettings -Audio 'Auto' -AudioBitrate 1536
    Assert-AudioSettings -Audio 'Eac3' -AudioBitrate 1536
    Assert-Throws -Message 'AC3 выше 640 кбит/с' -Pattern '768.*AC3.*640' -Body {
        Assert-AudioSettings -Audio 'Ac3' -AudioBitrate 768
    }
}

Test-Case 'Format-ByteSize форматирует GiB' {
    Assert-Equal '1.50 GiB' (Format-ByteSize ([int64](1.5GB))) 'размер в GiB'
}

Test-Case 'Parse-FrameRate разбирает рациональные значения' {
    $fps = Parse-FrameRate '24000/1001'
    Assert-True ([Math]::Abs($fps - 23.976023976) -lt 0.0001) ("неожиданный fps: {0}" -f $fps)
    Assert-Equal 0 (Parse-FrameRate '0/0') 'нулевой знаменатель'
    Assert-Equal 0 (Parse-FrameRate '') 'пустая строка'
    Assert-Equal 0 (Parse-FrameRate 'abc') 'некорректное значение'
}

Test-Case 'Test-VfrVideo отличает CFR от VFR' {
    $cfr = [pscustomobject]@{ avg_frame_rate = '24000/1001'; r_frame_rate = '24000/1001' }
    $vfr = [pscustomobject]@{ avg_frame_rate = '30000/1001'; r_frame_rate = '60000/1001' }
    $unknown = [pscustomobject]@{ avg_frame_rate = '0/0'; r_frame_rate = '0/0' }

    Assert-True (-not (Test-VfrVideo -Video $cfr)) 'CFR не должен считаться VFR'
    Assert-True (Test-VfrVideo -Video $vfr) 'VFR должен определяться'
    Assert-True (-not (Test-VfrVideo -Video $unknown)) 'неизвестный fps не должен считаться VFR'
}

Test-Case 'Get-FreeSpaceBytes и Assert-FreeSpace проверяют место на диске' {
    $probeDir = Join-Path ([IO.Path]::GetTempPath()) ('dovi_space_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $probeDir -Force | Out-Null
    try {
        $free = Get-FreeSpaceBytes -Path $probeDir
        Assert-True ($null -ne $free -and $free -gt 0) 'свободное место должно определяться'

        Assert-FreeSpace -Path $probeDir -RequiredBytes 1

        Assert-Throws -Message 'нехватка места' -Pattern 'Недостаточно свободного места.*требуется.*доступно' -Body {
            Assert-FreeSpace -Path $probeDir -RequiredBytes ([int64]::MaxValue)
        }
    } finally {
        Remove-Item -LiteralPath $probeDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-Case 'Remove-OrphanedTempDirs удаляет только осиротевшие .dovi_tmp_*' {
    $root = Join-Path ([IO.Path]::GetTempPath()) ('dovi_cleanup_' + [guid]::NewGuid().ToString('N'))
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

    try {
        $removed = Remove-OrphanedTempDirs -Roots @($root)
        Assert-Equal 1 $removed 'количество удалённых старых каталогов'
        Assert-True (-not (Test-Path -LiteralPath $oldDir)) 'старый каталог должен быть удалён'
        Assert-True (Test-Path -LiteralPath $newDir) 'свежий каталог без -Force не удаляется'
        Assert-True (Test-Path -LiteralPath $keepDir) 'посторонний каталог не удаляется'
        Assert-True (Test-Path -LiteralPath $tempFile) 'файл с похожим именем не удаляется'

        $removedForce = Remove-OrphanedTempDirs -Roots @($root) -Force
        Assert-Equal 1 $removedForce 'количество удалённых каталогов с -Force'
        Assert-True (-not (Test-Path -LiteralPath $newDir)) 'свежий каталог должен удаляться с -Force'
        Assert-True (Test-Path -LiteralPath $keepDir) 'посторонний каталог не удаляется с -Force'
    } finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-Case 'Remove-OrphanedTempDirs рекурсивно находит вложенные .dovi_tmp_*' {
    $root = Join-Path ([IO.Path]::GetTempPath()) ('dovi_cleanup_nested_' + [guid]::NewGuid().ToString('N'))
    $oldDir = Join-Path $root 'one\two\.dovi_tmp_nested_old'
    $newDir = Join-Path $root 'one\three\.dovi_tmp_nested_new'
    $keepDir = Join-Path $root 'one\two\.keep'

    New-Item -ItemType Directory -Path $oldDir, $newDir, $keepDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $oldDir 'source.hevc') -Value 'old'
    Set-Content -LiteralPath (Join-Path $newDir 'source.hevc') -Value 'new'
    (Get-Item -LiteralPath $oldDir).LastWriteTime = (Get-Date).AddDays(-2)
    (Get-Item -LiteralPath $newDir).LastWriteTime = Get-Date

    try {
        $removed = Remove-OrphanedTempDirs -Roots @($root)
        Assert-Equal 1 $removed 'количество удалённых вложенных старых каталогов'
        Assert-True (-not (Test-Path -LiteralPath $oldDir)) 'вложенный старый каталог должен быть удалён'
        Assert-True (Test-Path -LiteralPath $newDir) 'вложенный свежий каталог без -Force не удаляется'
        Assert-True (Test-Path -LiteralPath $keepDir) 'посторонний вложенный каталог не удаляется'

        $removedForce = Remove-OrphanedTempDirs -Roots @($root) -Force
        Assert-Equal 1 $removedForce 'количество удалённых вложенных каталогов с -Force'
        Assert-True (-not (Test-Path -LiteralPath $newDir)) 'вложенный свежий каталог должен удаляться с -Force'
    } finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-Case 'Remove-OrphanedTempDirs не обходит и не удаляет reparse points' {
    $base = Join-Path ([IO.Path]::GetTempPath()) ('dovi_cleanup_reparse_' + [guid]::NewGuid().ToString('N'))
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
        if ($LASTEXITCODE -ne 0) { throw 'не удалось создать junction для проверки' }
        $null = & cmd.exe /c ('mklink /J "{0}" "{1}"' -f $junctionTemp, $target)
        if ($LASTEXITCODE -ne 0) { throw 'не удалось создать junction .dovi_tmp_link для проверки' }

        $removed = Remove-OrphanedTempDirs -Roots @($root) -Force
        Assert-Equal 0 $removed 'reparse point не должен считаться осиротевшим каталогом'
        Assert-True (Test-Path -LiteralPath $victim) 'содержимое цели junction не должно удаляться'
        Assert-True (Test-Path -LiteralPath $junction) 'junction не должен удаляться'
        Assert-True (Test-Path -LiteralPath $junctionTemp) 'junction с именем .dovi_tmp_* не должен удаляться'
    } finally {
        if (Test-Path -LiteralPath $junction) { $null = & cmd.exe /c ('rmdir "{0}"' -f $junction) }
        if (Test-Path -LiteralPath $junctionTemp) { $null = & cmd.exe /c ('rmdir "{0}"' -f $junctionTemp) }
        Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-Case 'Remove-OrphanedTempDirs защищает активные временные каталоги по маркеру' {
    $root = Join-Path ([IO.Path]::GetTempPath()) ('dovi_cleanup_active_' + [guid]::NewGuid().ToString('N'))
    $activeDir = Join-Path $root '.dovi_tmp_active'
    $reusedPidDir = Join-Path $root '.dovi_tmp_reused_pid'

    New-Item -ItemType Directory -Path $activeDir, $reusedPidDir -Force | Out-Null
    Set-TempDirMarker -Path $activeDir
    Set-Content -LiteralPath (Join-Path $activeDir 'source.hevc') -Value 'active'
    (Get-Item -LiteralPath $activeDir).LastWriteTime = (Get-Date).AddDays(-2)
    Set-Content -LiteralPath (Join-Path $reusedPidDir '.dovi_active') -Value ("{0} {1}" -f $PID, 1)
    (Get-Item -LiteralPath $reusedPidDir).LastWriteTime = (Get-Date).AddDays(-2)

    try {
        $removed = Remove-OrphanedTempDirs -Roots @($root) -Force
        Assert-Equal 1 $removed 'должен удаляться только каталог с чужим PID'
        Assert-True (Test-Path -LiteralPath $activeDir) 'активный временный каталог не должен удаляться'
        Assert-True (-not (Test-Path -LiteralPath $reusedPidDir)) 'каталог с переиспользованным PID должен удаляться'
    } finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-Case 'Get-LaunchParametersText форматирует параметры для лога' {
    $lines = @(Get-LaunchParametersText -BoundParameters ([ordered]@{
        Path   = @('a.mkv', 'b.mkv')
        Mode   = 'Auto'
        Force  = $true
        OutDir = ''
    }))
    $text = $lines -join "`n"
    Assert-True ($text -match '-Path: a\.mkv, b\.mkv') 'массив путей должен перечисляться через запятую'
    Assert-True ($text -match '-Mode: Auto') 'строковый параметр'
    Assert-True ($text -match '-Force: вкл\.') 'включённый switch'
    Assert-True ($text -match '-OutDir: \(пусто\)') 'пустое значение'

    $emptyLines = @(Get-LaunchParametersText -BoundParameters @{})
    Assert-Equal 1 $emptyLines.Count 'строка для пустого набора параметров'
    Assert-True ($emptyLines[0] -match 'нет параметров') 'пустой набор параметров'
}

Test-Case 'Initialize-ConverterLog и Write-LogLine создают лог с временными метками' {
    $oldLogFile = $script:LogFilePath
    $logRoot = Join-Path ([IO.Path]::GetTempPath()) ('dovi_log_test_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $logRoot -Force | Out-Null
    try {
        Assert-Throws -Message 'взаимоисключающие параметры лога' -Pattern 'одновременно.*LogPath.*LogDir' -Body {
            Initialize-ConverterLog -LogPath (Join-Path $logRoot 'one.log') -LogDir $logRoot
        }

        $logFile = Initialize-ConverterLog -LogDir $logRoot
        Assert-True ($logFile -and (Test-Path -LiteralPath $logFile)) 'лог в -LogDir должен создаваться'
        Assert-True ($logFile -match 'Convert-DolbyVisionMp4_\d{8}_\d{6}_\d+\.log$') 'имя автоматического лога'

        Write-LogLine 'первая строка'
        Write-LogLine "строка один`nстрока два"
        $text = Get-Content -LiteralPath $logFile -Raw
        Assert-True ($text -match '\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] первая строка') 'строка лога с отметкой времени'
        Assert-True ($text -match 'строка один\r?\n\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] строка два') 'многострочная запись лога'

        $explicitLog = Join-Path $logRoot 'explicit.log'
        Assert-Equal $explicitLog (Initialize-ConverterLog -LogPath $explicitLog) 'явный путь лога'
        Write-LogLine 'явная запись'
        Assert-True ((Get-Content -LiteralPath $explicitLog -Raw) -match 'явная запись') 'запись в явный лог'
    } finally {
        $script:LogFilePath = $oldLogFile
        if (Test-Path -LiteralPath $logRoot) {
            Remove-Item -LiteralPath $logRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Test-Case 'Get-ToolVersionLines выводит версии и статусы из preflight' {
    $preflight = [pscustomobject]@{
        Checks = @(
            [pscustomobject]@{ Name = 'ffmpeg'; Details = '9.1 (C:\ffmpeg.exe)'; Status = 'OK' }
            [pscustomobject]@{ Name = 'dovi_tool'; Details = 'не найден (нужен только для Profile 7)'; Status = 'WARN' }
        )
    }
    $text = (@(Get-ToolVersionLines -Preflight $preflight)) -join "`n"
    Assert-True ($text -match 'ffmpeg: 9\.1 .*\[OK\]') 'строка ffmpeg'
    Assert-True ($text -match 'dovi_tool: .*\[WARN\]') 'строка dovi_tool'
    Assert-True ($text -match 'ffprobe: не проверено') 'отсутствующая проверка ffprobe'
}

Test-Case 'Format-CommandLine использует общее экранирование аргументов' {
    $line = Format-CommandLine 'C:\ffmpeg.exe' @('title=He said "Hi"', 'path with space\')
    Assert-Equal '"C:\ffmpeg.exe" "title=He said \"Hi\"" "path with space\\"' $line 'команда с кавычками и завершающим слэшем'
}

Test-Case 'Invoke-Native добавляет последние строки stderr в исключение при -Quiet без лога' {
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

        Assert-True ([bool]($message -match 'кодом 7')) 'сообщение содержит код возврата'
        Assert-True ([bool]($message -match 'native-stderr-tail')) 'сообщение содержит stderr при -Quiet'
        Assert-True ([bool]($message -match 'last-error-line')) 'сообщение содержит последние строки stderr'
    } finally {
        $script:UiLevel = $oldUiLevel
        $script:LogFilePath = $oldLogFile
    }
}

Test-Case 'Get-ConversionOutputPath сохраняет папку-источник в OutDir' {
    $root = Join-Path ([IO.Path]::GetTempPath()) ('dovi_paths_' + [guid]::NewGuid().ToString('N'))
    $movieDir = Join-Path $root 'Movies'
    $nestedDir = Join-Path $movieDir 'Nested'
    New-Item -ItemType Directory -Path $nestedDir -Force | Out-Null
    $explicitFile = Join-Path $movieDir 'movie.mkv'
    $nestedFile = Join-Path $nestedDir 'movie.mkv'
    Set-Content -LiteralPath $explicitFile -Value 'a'
    Set-Content -LiteralPath $nestedFile -Value 'b'
    $outDir = Join-Path $root 'Out'
    try {
        $explicitOut = Get-ConversionOutputPath -File (Get-Item -LiteralPath $explicitFile) -InputRoot $null -OutDir $outDir
        Assert-Equal (Join-Path (Join-Path $outDir 'Movies') 'movie_dv.mp4') $explicitOut 'путь для явного файла'

        $folderOut = Get-ConversionOutputPath -File (Get-Item -LiteralPath $nestedFile) -InputRoot $movieDir -OutDir $outDir
        Assert-Equal (Join-Path (Join-Path (Join-Path $outDir 'Movies') 'Nested') 'movie_dv.mp4') $folderOut 'путь для файла из папки'

        $sameDirOut = Get-ConversionOutputPath -File (Get-Item -LiteralPath $explicitFile) -InputRoot $null -OutDir ''
        Assert-Equal (Join-Path $movieDir 'movie_dv.mp4') $sameDirOut 'путь рядом с исходником'
    } finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-Case 'Get-OutputPathCollisionErrors находит коллизии итоговых путей' {
    $fileA = [pscustomobject]@{ FullName = 'C:\in\a\movie.mkv' }
    $fileB = [pscustomobject]@{ FullName = 'C:\in\b\movie.mkv' }
    $fileC = [pscustomobject]@{ FullName = 'C:\in\c\other.mkv' }
    $entries = @(
        [pscustomobject]@{ File = $fileA; OutputPath = 'C:\out\same\movie_dv.mp4' }
        [pscustomobject]@{ File = $fileB; OutputPath = 'c:\OUT\SAME\movie_dv.mp4' }
        [pscustomobject]@{ File = $fileC; OutputPath = 'C:\out\other\other_dv.mp4' }
    )

    $collisions = @(Get-OutputPathCollisionErrors -Entries $entries)
    Assert-Equal 1 $collisions.Count 'количество коллизий'
    Assert-Equal 2 $collisions[0].Files.Count 'число конфликтующих файлов'
    Assert-True ($collisions[0].Message -match 'Конфликт итоговых путей.*movie_dv\.mp4.*movie\.mkv') 'понятное сообщение о коллизии'

    $single = @(
        [pscustomobject]@{ File = $fileA; OutputPath = 'C:\out\a\movie_dv.mp4' }
        [pscustomobject]@{ File = $fileB; OutputPath = 'C:\out\b\movie_dv.mp4' }
    )
    Assert-Equal 0 (@(Get-OutputPathCollisionErrors -Entries $single)).Count 'без коллизий ошибок нет'
}

Write-Host ("Итого: PASS {0}, FAIL {1}" -f $script:Passed, $script:Failed)
if ($script:Failed -gt 0) { exit 1 }
