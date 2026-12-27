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
    $bsfs = "dovi_rpu`ndovi_split`nhevc_metadata"
    Assert-True (Test-ListContainsName -Output $bsfs -Name 'dovi_rpu') 'dovi_rpu должен находиться'
    Assert-True (Test-ListContainsName -Output $bsfs -Name 'dovi_split') 'dovi_split должен находиться'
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
    Assert-Equal 7 $result.Failures.Count 'количество ошибок обязательных компонентов'
    Assert-Equal 1 $result.Warnings.Count 'dovi_tool должен давать предупреждение, а не ошибку'
    Assert-Equal 'dovi_tool' $result.Warnings[0].Name 'предупреждение относится к dovi_tool'
    Assert-Equal 8 $result.Checks.Count 'общее количество строк проверки'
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

Write-Host ("Итого: PASS {0}, FAIL {1}" -f $script:Passed, $script:Failed)
if ($script:Failed -gt 0) { exit 1 }
