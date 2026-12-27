# Тесты вспомогательных функций инспектора Get-DolbyVisionInfo.ps1.
# Запуск: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-InspectorHelpers.ps1

$ErrorActionPreference = 'Stop'

$scriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts\Get-DolbyVisionInfo.ps1'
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

function Assert-Match {
    param([string]$Text, [string]$Pattern, [string]$Message)
    if ($Text -notmatch $Pattern) {
        throw ("{0}: '{1}' не соответствует шаблону '{2}'" -f $Message, $Text, $Pattern)
    }
}

function New-DvInfoForTest {
    param(
        [bool]$HasDv = $true,
        $Profile = 8,
        [string]$ProfileLabel = '8.1',
        [string]$ContainerKind = 'MP4',
        [string]$CodecTag = 'dvh1',
        [bool]$HasConfigRecord = $true,
        [bool]$ConfigValid = $true,
        [bool]$CheckIncomplete = $false
    )

    return [pscustomobject]@{
        HasDv           = $HasDv
        Profile         = $Profile
        ProfileLabel    = $ProfileLabel
        Level           = 6
        BlPresent       = 1
        ElPresent       = 0
        RpuPresent      = 1
        BlCompat        = 1
        HasConfigRecord = $HasConfigRecord
        ConfigValid     = $ConfigValid
        CodecTag        = $CodecTag
        ContainerKind   = $ContainerKind
        Source          = 'test'
        FallbackStatus  = ''
        CheckIncomplete = $CheckIncomplete
    }
}

Test-Case 'ConvertFrom-DoviInfoJson извлекает dovi_profile из JSON-вывода dovi_tool' {
    $text = "Parsing RPU file...`n{`n  `"dovi_profile`": 8,`n  `"header`": { `"rpu_type`": 2 }`n}"
    Assert-Equal 8 (ConvertFrom-DoviInfoJson $text) 'профиль из JSON с префиксом'

    $profile5 = '{ "dovi_profile": 5 }'
    Assert-Equal 5 (ConvertFrom-DoviInfoJson $profile5) 'профиль из чистого JSON'

    Assert-True ($null -eq (ConvertFrom-DoviInfoJson '')) 'пустой вывод не разбирается'
    Assert-True ($null -eq (ConvertFrom-DoviInfoJson 'Profile: 8')) 'текстовый вывод без JSON не разбирается'
    Assert-True ($null -eq (ConvertFrom-DoviInfoJson '{ broken json }')) 'битый JSON не разбирается'
    Assert-True ($null -eq (ConvertFrom-DoviInfoJson '{ "header": {} }')) 'JSON без dovi_profile не разбирается'
}

Test-Case 'Test-DvConfigValid проверяет профиль и версию DOVI configuration record' {
    $valid = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_version_major = 1; dv_profile = 8 }
    $validNoVersion = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_profile = 5 }
    $noProfile = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_version_major = 1 }
    $badVersion = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_version_major = 0; dv_profile = 8 }
    $zeroProfile = [pscustomobject]@{ side_data_type = 'DOVI configuration record'; dv_version_major = 1; dv_profile = 0 }

    Assert-True (Test-DvConfigValid $valid) 'корректная запись с профилем 8'
    Assert-True (Test-DvConfigValid $validNoVersion) 'запись без версии, но с профилем'
    Assert-True (-not (Test-DvConfigValid $noProfile)) 'запись без профиля некорректна'
    Assert-True (-not (Test-DvConfigValid $badVersion)) 'нулевая версия некорректна'
    Assert-True (-not (Test-DvConfigValid $zeroProfile)) 'нулевой профиль некорректен'
    Assert-True (-not (Test-DvConfigValid $null)) 'отсутствующая запись некорректна'
}

Test-Case 'Get-ContainerKind различает MKV, MP4 и MOV' {
    Assert-Equal 'MKV' (Get-ContainerKind -FormatName 'matroska,webm' -File 'movie.mkv') 'MKV'
    Assert-Equal 'MP4' (Get-ContainerKind -FormatName 'mov,mp4,m4a,3gp,3g2,mj2' -File 'movie.mp4') 'MP4'
    Assert-Equal 'MOV' (Get-ContainerKind -FormatName 'mov,mp4,m4a,3gp,3g2,mj2' -File 'movie.mov') 'MOV'
}

Test-Case 'Get-DvInfo читает DOVI config и не запускает fallback для MP4' {
    $probe = [pscustomobject]@{ format = [pscustomobject]@{ format_name = 'matroska,webm' } }
    $side = [pscustomobject]@{
        side_data_type                = 'DOVI configuration record'
        dv_version_major              = 1
        dv_profile                    = 8
        dv_level                      = 6
        bl_present_flag               = 1
        el_present_flag               = 0
        rpu_present_flag              = 1
        dv_bl_signal_compatibility_id = 1
    }
    $video = [pscustomobject]@{
        codec_name     = 'hevc'
        codec_tag_string = '[0][0][0][0]'
        side_data_list = @($side)
    }

    $info = Get-DvInfo -Probe $probe -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' -NoDoviTool $true
    Assert-True $info.HasDv 'DV должен определяться по side_data'
    Assert-Equal 8 $info.Profile 'профиль из side_data'
    Assert-Equal '8.1' $info.ProfileLabel 'подпись профиля'
    Assert-True $info.HasConfigRecord 'запись конфигурации присутствует'
    Assert-True $info.ConfigValid 'запись конфигурации корректна'
    Assert-Equal 'MKV' $info.ContainerKind 'тип контейнера'

    $mp4Video = [pscustomobject]@{
        codec_name       = 'hevc'
        codec_tag_string = 'dvh1'
        side_data_list   = @()
    }
    $mp4Info = Get-DvInfo -Probe $probe -Video $mp4Video -File 'movie.mp4' -FormatName 'mov,mp4,m4a,3gp,3g2,mj2'
    Assert-True $mp4Info.HasDv 'DV-тег без записи конфигурации считается признаком DV'
    Assert-True ($null -eq $mp4Info.Profile) 'профиль без DOVI config неизвестен'
    Assert-True (-not $mp4Info.HasConfigRecord) 'DOVI config отсутствует'
    Assert-Equal 'not_applicable' $mp4Info.FallbackStatus 'fallback для MP4 не запускается'

    $plainMp4 = [pscustomobject]@{
        codec_name       = 'hevc'
        codec_tag_string = 'hvc1'
        side_data_list   = @()
    }
    $plainInfo = Get-DvInfo -Probe $probe -Video $plainMp4 -File 'movie.mp4' -FormatName 'mov,mp4,m4a,3gp,3g2,mj2'
    Assert-True (-not $plainInfo.HasDv) 'hvc1 без DOVI config не является DV'
    Assert-Equal 'not_applicable' $plainInfo.FallbackStatus 'fallback для MP4 не запускается и без тега'
}

Test-Case 'Get-DvInfo уважает -NoDoviTool для MKV' {
    $probe = [pscustomobject]@{ format = [pscustomobject]@{ format_name = 'matroska,webm' } }
    $video = [pscustomobject]@{
        codec_name       = 'hevc'
        codec_tag_string = '[0][0][0][0]'
        side_data_list   = @()
    }
    $info = Get-DvInfo -Probe $probe -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' -NoDoviTool $true
    Assert-True (-not $info.HasDv) 'без side_data и fallback DV не найден'
    Assert-Equal 'disabled' $info.FallbackStatus 'fallback отключён флагом'
    Assert-Match $info.Source 'отключён' 'источник указывает на отключённый dovi_tool'
}

Test-Case 'Invoke-Capture прерывает долгий процесс по таймауту' {
    $psExe = (Get-Process -Id $PID).Path
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $res = Invoke-Capture -Exe $psExe -Arguments @('-NoProfile', '-Command', 'Start-Sleep -Seconds 15') -TimeoutSeconds 1
    $sw.Stop()

    Assert-True $res.TimedOut 'долгий процесс должен быть помечен таймаутом'
    Assert-Equal -2 $res.ExitCode 'код возврата при таймауте'
    Assert-True ($sw.Elapsed.TotalSeconds -lt 8) 'таймаут не должен ждать завершения процесса'
}

Test-Case 'Get-LgVideoVerdict: MKV с DV требует remux в MP4' {
    $verdict = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MKV' -CodecTag '')
    Assert-Match $verdict 'MKV' 'вердикт упоминает MKV'
    Assert-Match $verdict 'remux в MP4' 'вердикт требует remux в MP4'
    Assert-Match $verdict 'Profile 8\.1' 'вердикт содержит профиль'
}

Test-Case 'Get-LgVideoVerdict: корректный MP4 с DV-тегом и config — OK' {
    $verdictDvh1 = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag 'dvh1')
    Assert-Match $verdictDvh1 '^OK' 'dvh1 + DOVI config должен быть OK'

    $verdictDvhe = Get-LgVideoVerdict (New-DvInfoForTest -Profile 5 -ProfileLabel '5' -ContainerKind 'MP4' -CodecTag 'dvhe')
    Assert-Match $verdictDvhe '^OK' 'dvhe + DOVI config должен быть OK'
}

Test-Case 'Get-LgVideoVerdict: MP4 с hev1/hvc1 не подходит для LG' {
    foreach ($tag in @('hev1', 'hvc1')) {
        $verdict = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag $tag)
        Assert-Match $verdict ("тег '{0}' не подходит" -f $tag) 'вердикт должен называть неподходящий тег'
        Assert-Match $verdict 'remux в MP4' 'вердикт должен предлагать remux'
    }

    $verdict5 = Get-LgVideoVerdict (New-DvInfoForTest -Profile 5 -ProfileLabel '5' -ContainerKind 'MP4' -CodecTag 'hev1')
    Assert-Match $verdict5 'Profile 5' 'вердикт должен сохранять профиль'
}

Test-Case 'Get-LgVideoVerdict: MP4 без корректного DOVI config требует remux' {
    $noConfig = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag 'dvh1' -HasConfigRecord $false -ConfigValid $false)
    Assert-Match $noConfig 'нет DOVI configuration record' 'отсутствие записи конфигурации'
    Assert-Match $noConfig 'remux в MP4' 'предлагается remux'

    $badConfig = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag 'dvh1' -HasConfigRecord $true -ConfigValid $false)
    Assert-Match $badConfig 'некорректный DOVI configuration record' 'некорректная запись конфигурации'

    $both = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag 'hev1' -HasConfigRecord $false -ConfigValid $false)
    Assert-Match $both 'нет DOVI configuration record' 'указывается отсутствие config'
    Assert-Match $both "тег 'hev1' не подходит" 'указывается неподходящий тег'
}

Test-Case 'Get-LgVideoVerdict: тег DV без config и профиля даёт понятный вердикт' {
    $info = [pscustomobject]@{
        HasDv           = $true
        Profile         = $null
        ProfileLabel    = $null
        HasConfigRecord = $false
        ConfigValid     = $false
        CodecTag        = 'dvh1'
        ContainerKind   = 'MP4'
        Source          = 'test'
        CheckIncomplete = $false
    }
    $verdict = Get-LgVideoVerdict $info
    Assert-Match $verdict 'DOVI configuration record' 'вердикт указывает отсутствие config'
    Assert-Match $verdict 'профиль' 'вердикт указывает отсутствие профиля'
}

Test-Case 'Get-LgVideoVerdict: Profile 7 требует конвертацию и remux' {
    $verdict = Get-LgVideoVerdict (New-DvInfoForTest -Profile 7 -ProfileLabel '7' -ContainerKind 'MKV' -CodecTag '')
    Assert-Match $verdict '7 → 8\.1' 'конвертация Profile 7'
    Assert-Match $verdict 'remux в MP4' 'remux в MP4'
}

Test-Case 'Get-LgVideoVerdict: профили вне 5/7/8 явно не поддерживаются LG' {
    foreach ($profile in @(4, 6, 9)) {
        $verdict = Get-LgVideoVerdict (New-DvInfoForTest -Profile $profile -ProfileLabel ([string]$profile) -ContainerKind 'MP4' -CodecTag 'dvh1')
        Assert-Match $verdict ("Profile {0} не поддерживается LG" -f $profile) 'вердикт называет неподдерживаемый профиль'
        Assert-Match $verdict 'Profile 5 и 8\.x' 'вердикт перечисляет поддерживаемые профили'
        Assert-Match $verdict 'рекомендуется' 'вердикт содержит рекомендацию'
        Assert-True ($verdict -notmatch '^OK') 'неподдерживаемый профиль не должен получать OK'
    }
}

Test-Case 'Get-LgVideoVerdict: без DV и таймаут fallback' {
    $noDv = Get-LgVideoVerdict (New-DvInfoForTest -HasDv $false -Profile $null)
    Assert-Match $noDv 'без Dolby Vision' 'вердикт для файла без DV'

    $timeout = Get-LgVideoVerdict (New-DvInfoForTest -HasDv $false -Profile $null -CheckIncomplete $true)
    Assert-Match $timeout 'таймаут' 'вердикт должен отличать таймаут проверки'
    Assert-Match $timeout 'не подтверждён' 'DV не подтверждён при таймауте'
}

Write-Host ("Итого: PASS {0}, FAIL {1}" -f $script:Passed, $script:Failed)
if ($script:Failed -gt 0) { exit 1 }
