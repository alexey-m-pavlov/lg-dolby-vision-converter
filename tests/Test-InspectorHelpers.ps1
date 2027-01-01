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

function New-DvInfoForTest {
    param(
        [bool]$HasDv = $true,
        $DvProfile = 8,
        [string]$ProfileLabel = '8.1',
        [string]$ContainerKind = 'MP4',
        [string]$CodecTag = 'dvh1',
        [bool]$HasConfigRecord = $true,
        [bool]$ConfigValid = $true,
        [bool]$CheckIncomplete = $false,
        [string]$DetectionStatus = ''
    )

    if (-not $DetectionStatus) {
        if ($HasDv) {
            $DetectionStatus = 'found'
        } elseif ($CheckIncomplete) {
            $DetectionStatus = 'timeout'
        } else {
            $DetectionStatus = 'not_found'
        }
    }

    return [pscustomobject]@{
        HasDv           = $HasDv
        Profile         = $DvProfile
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
        DetectionStatus = $DetectionStatus
        CheckIncomplete = $CheckIncomplete
    }
}

$script:DoviMock = Join-Path (Join-Path (Join-Path $PSScriptRoot 'mocks') 'dovi_tool') 'dovi_tool.cmd'
$script:FfprobeMock = Join-Path (Join-Path (Join-Path $PSScriptRoot 'mocks') 'ffprobe') 'ffprobe.cmd'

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

    $info = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' -NoDoviTool $true
    Assert-True $info.HasDv 'DV должен определяться по side_data'
    Assert-Equal 8 $info.Profile 'профиль из side_data'
    Assert-Equal '8.1' $info.ProfileLabel 'подпись профиля'
    Assert-True $info.HasConfigRecord 'запись конфигурации присутствует'
    Assert-True $info.ConfigValid 'запись конфигурации корректна'
    Assert-Equal 'MKV' $info.ContainerKind 'тип контейнера'
    Assert-Equal 'found' $info.DetectionStatus 'статус определения из side_data'
    Assert-True (-not $info.CheckIncomplete) 'проверка по side_data полная'

    $mp4Video = [pscustomobject]@{
        codec_name       = 'hevc'
        codec_tag_string = 'dvh1'
        side_data_list   = @()
    }
    $mp4Info = Get-DvInfo -Video $mp4Video -File 'movie.mp4' -FormatName 'mov,mp4,m4a,3gp,3g2,mj2'
    Assert-True $mp4Info.HasDv 'DV-тег без записи конфигурации считается признаком DV'
    Assert-True ($null -eq $mp4Info.Profile) 'профиль без DOVI config неизвестен'
    Assert-True (-not $mp4Info.HasConfigRecord) 'DOVI config отсутствует'
    Assert-Equal 'not_applicable' $mp4Info.FallbackStatus 'fallback для MP4 не запускается'

    $plainMp4 = [pscustomobject]@{
        codec_name       = 'hevc'
        codec_tag_string = 'hvc1'
        side_data_list   = @()
    }
    $plainInfo = Get-DvInfo -Video $plainMp4 -File 'movie.mp4' -FormatName 'mov,mp4,m4a,3gp,3g2,mj2'
    Assert-True (-not $plainInfo.HasDv) 'hvc1 без DOVI config не является DV'
    Assert-Equal 'not_applicable' $plainInfo.FallbackStatus 'fallback для MP4 не запускается и без тега'
    Assert-Equal 'not_found' $plainInfo.DetectionStatus 'MP4 без DV-тега и config — подтверждённое отсутствие DV'
    Assert-True (-not $plainInfo.CheckIncomplete) 'проверка MP4 без DV полная'
}

Test-Case 'Get-DvInfo уважает -NoDoviTool для MKV' {
    $video = [pscustomobject]@{
        codec_name       = 'hevc'
        codec_tag_string = '[0][0][0][0]'
        side_data_list   = @()
    }
    $info = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' -NoDoviTool $true
    Assert-True (-not $info.HasDv) 'без side_data и fallback DV не найден'
    Assert-Equal 'disabled' $info.FallbackStatus 'fallback отключён флагом'
    Assert-Equal 'disabled' $info.DetectionStatus 'статус отключённой проверки'
    Assert-True $info.CheckIncomplete 'отключённая проверка неполная'
    Assert-Match $info.Source 'отключён' 'источник указывает на отключённый dovi_tool'
}

Test-Case 'Get-DvInfo различает dovi_tool_missing, parse_failed, no_rpu, error и timeout' {
    $video = [pscustomobject]@{
        codec_name       = 'hevc'
        codec_tag_string = '[0][0][0][0]'
        side_data_list   = @()
    }

    $missing = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
        -NoDoviTool $false -DoviToolPath ''
    Assert-True (-not $missing.HasDv) 'без dovi_tool DV не подтверждён'
    Assert-Equal 'dovi_tool_missing' $missing.FallbackStatus 'fallback-статус отсутствующего dovi_tool'
    Assert-Equal 'tool_missing' $missing.DetectionStatus 'статус отсутствующего dovi_tool'
    Assert-True $missing.CheckIncomplete 'проверка без dovi_tool неполная'
    Assert-Match $missing.Source 'не найден' 'источник указывает на отсутствующий dovi_tool'

    $oldMode = $env:GR_TEST_DOVI_MODE
    $oldProfile = $env:GR_TEST_DOVI_RPU_PROFILE
    $oldArgsFile = $env:GR_TEST_MOCK_ARGS_FILE
    $argsFile = Join-Path ([IO.Path]::GetTempPath()) ('dovi_mock_args_' + [guid]::NewGuid().ToString('N') + '.txt')
    try {
        $env:GR_TEST_MOCK_ARGS_FILE = $argsFile
        $env:GR_TEST_DOVI_MODE = 'parse_failed'
        $env:GR_TEST_DOVI_RPU_PROFILE = $null
        $parseFailed = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
            -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 5
        Assert-True (-not $parseFailed.HasDv) 'parse_failed не подтверждает DV'
        Assert-Equal 'parse_failed' $parseFailed.FallbackStatus 'fallback-статус parse_failed'
        Assert-Equal 'error' $parseFailed.DetectionStatus 'parse_failed — статус ошибки'
        Assert-True $parseFailed.CheckIncomplete 'parse_failed — неполная проверка'

        $env:GR_TEST_DOVI_MODE = 'error'
        $toolError = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
            -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 5
        Assert-Equal 'error' $toolError.FallbackStatus 'fallback-статус ошибки dovi_tool'
        Assert-Equal 'error' $toolError.DetectionStatus 'статус ошибки dovi_tool'
        Assert-True $toolError.CheckIncomplete 'ошибка dovi_tool — неполная проверка'
        Assert-Match $toolError.ErrorText 'simulated extract error' 'stderr dovi_tool сохраняется в результате'
        Assert-Match $toolError.Source 'simulated extract error' 'stderr dovi_tool включается в сообщение об ошибке'

        $env:GR_TEST_DOVI_MODE = $null
        $noRpu = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
            -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 5
        Assert-True (-not $noRpu.HasDv) 'no_rpu не подтверждает DV'
        Assert-Equal 'no_rpu' $noRpu.FallbackStatus 'fallback-статус no_rpu'
        Assert-Equal 'not_found' $noRpu.DetectionStatus 'no_rpu — подтверждённое отсутствие DV'
        Assert-True (-not $noRpu.CheckIncomplete) 'no_rpu — полная проверка'

        $env:GR_TEST_DOVI_MODE = 'timeout'
        $timedOut = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
            -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 1
        Assert-True (-not $timedOut.HasDv) 'timeout не подтверждает DV'
        Assert-Equal 'timeout' $timedOut.FallbackStatus 'fallback-статус timeout'
        Assert-Equal 'timeout' $timedOut.DetectionStatus 'статус timeout'
        Assert-True $timedOut.CheckIncomplete 'timeout — неполная проверка'

        $env:GR_TEST_DOVI_MODE = 'rpu'
        $env:GR_TEST_DOVI_RPU_PROFILE = '8'
        $found = Get-DvInfo -Video $video -File 'movie.mkv' -FormatName 'matroska,webm' `
            -DoviToolPath $script:DoviMock -DoviTimeoutSeconds 5
        Assert-True $found.HasDv 'RPU подтверждает DV'
        Assert-Equal 8 $found.Profile 'профиль из RPU'
        Assert-True (-not $found.HasConfigRecord) 'DOVI config отсутствует при определении по RPU'
        Assert-Equal 'found' $found.DetectionStatus 'статус найденного по RPU DV'
        Assert-True (-not $found.CheckIncomplete) 'проверка по RPU полная'
    } finally {
        $env:GR_TEST_DOVI_MODE = $oldMode
        $env:GR_TEST_DOVI_RPU_PROFILE = $oldProfile
        $env:GR_TEST_MOCK_ARGS_FILE = $oldArgsFile
        if (Test-Path -LiteralPath $argsFile) {
            Remove-Item -LiteralPath $argsFile -Force -ErrorAction SilentlyContinue
        }
    }
}

Test-Case 'ConvertTo-ProcessArguments экранирует кавычки, слэши и пустые аргументы' {
    Assert-Equal '""' (ConvertTo-ProcessArguments @('')) 'пустой аргумент'
    Assert-Equal 'plain' (ConvertTo-ProcessArguments @('plain')) 'простой аргумент'
    Assert-Equal '"with space"' (ConvertTo-ProcessArguments @('with space')) 'аргумент с пробелом'
    Assert-Equal '"He said \"Hi\""' (ConvertTo-ProcessArguments @('He said "Hi"')) 'кавычки в аргументе'
    Assert-Equal '"a\\\"b"' (ConvertTo-ProcessArguments @('a\"b')) 'обратный слэш перед кавычкой'
    Assert-Equal '"path with space\\"' (ConvertTo-ProcessArguments @('path with space\')) 'завершающий обратный слэш'
    Assert-Equal '"\""' (ConvertTo-ProcessArguments @('"')) 'аргумент из одной кавычки'
    Assert-Equal '"" "with space" plain' (ConvertTo-ProcessArguments @('', 'with space', 'plain')) 'несколько аргументов'
}

Test-Case 'ConvertTo-ProcessArguments передаёт спецсимволы во внешний процесс без искажений' {
    $psExe = (Get-Process -Id $PID).Path
    $argScript = Join-Path ([IO.Path]::GetTempPath()) ('dovi_args_' + [guid]::NewGuid().ToString('N') + '.ps1')
    $content = @(
        'param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Items)'
        '[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)'
        'foreach ($item in $Items) { [Console]::Out.WriteLine([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]$item))) }'
    ) -join "`r`n"
    [IO.File]::WriteAllText($argScript, $content, [Text.Encoding]::ASCII)
    try {
        $expectedArgs = @('He said "Hi"', 'a\"b', 'path with space\trailing\', 'quote"slash\')
        $captureArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $argScript) + $expectedArgs
        $res = Invoke-Capture -Exe $psExe -Arguments $captureArgs
        Assert-Equal 0 $res.ExitCode ('код возврата разбора аргументов: ' + $res.StandardError)
        $actualArgs = @(([string]$res.Output).Trim() -split "`r?`n" | Where-Object { $_ -ne '' } | ForEach-Object {
            [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($_))
        })
        Assert-Equal $expectedArgs.Count $actualArgs.Count 'количество переданных аргументов'
        for ($i = 0; $i -lt $expectedArgs.Count; $i++) {
            Assert-Equal $expectedArgs[$i] $actualArgs[$i] ("аргумент {0}" -f $i)
        }
    } finally {
        if (Test-Path -LiteralPath $argScript) {
            Remove-Item -LiteralPath $argScript -Force -ErrorAction SilentlyContinue
        }
    }
}

Test-Case 'Invoke-Capture возвращает StandardError и код ошибки' {
    $psExe = (Get-Process -Id $PID).Path
    $res = Invoke-Capture -Exe $psExe -Arguments @(
        '-NoProfile', '-Command', "[Console]::Error.WriteLine('capture-stderr-line'); exit 3"
    )

    Assert-Equal 3 $res.ExitCode 'код возврата внешнего процесса'
    Assert-Match ([string]$res.StandardError) 'capture-stderr-line' 'stderr возвращается в StandardError'
    Assert-True (-not $res.TimedOut) 'обычная ошибка не должна быть таймаутом'
}

Test-Case 'Get-MediaProbe включает stderr ffprobe в сообщение об ошибке' {
    $oldRealFfprobe = $env:GR_TEST_REAL_FFPROBE
    try {
        $env:GR_TEST_REAL_FFPROBE = $null
        Assert-Throws -Message 'stderr ffprobe в ошибке' -Pattern '(?s)ffprobe не смог прочитать файл.*GR_TEST_REAL_FFPROBE is not set' -Body {
            Get-MediaProbe -File 'missing.mkv' -FfprobePath $script:FfprobeMock
        }
    } finally {
        $env:GR_TEST_REAL_FFPROBE = $oldRealFfprobe
    }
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

Test-Case 'Invoke-Capture при таймауте завершает дочерние процессы' {
    $psExe = (Get-Process -Id $PID).Path
    $pidFile = Join-Path ([IO.Path]::GetTempPath()) ('dovi_child_' + [guid]::NewGuid().ToString('N') + '.pid')
    $parentScript = Join-Path ([IO.Path]::GetTempPath()) ('dovi_parent_' + [guid]::NewGuid().ToString('N') + '.ps1')
    $parentContent = @(
        'param([string]$PidFile)'
        '$child = Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList @(''-NoProfile'', ''-Command'', ''Start-Sleep -Seconds 30'') -PassThru'
        'Set-Content -LiteralPath $PidFile -Value $child.Id'
        'Start-Sleep -Seconds 30'
    ) -join "`r`n"
    [IO.File]::WriteAllText($parentScript, $parentContent, [Text.Encoding]::ASCII) | Out-Null
    $childPid = 0
    try {
        $res = Invoke-Capture -Exe $psExe -Arguments @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $parentScript, $pidFile
        ) -TimeoutSeconds 4
        Assert-True $res.TimedOut 'родительский процесс должен быть помечен таймаутом'
        Assert-True (Test-Path -LiteralPath $pidFile) 'дочерний процесс должен успеть запуститься'
        $childPid = [int](Get-Content -LiteralPath $pidFile -Raw).Trim()

        $stopped = $false
        for ($i = 0; $i -lt 30; $i++) {
            $child = Get-Process -Id $childPid -ErrorAction SilentlyContinue
            if (-not $child) {
                $stopped = $true
                break
            }
            Start-Sleep -Milliseconds 100
        }
        Assert-True $stopped 'дочерний процесс должен быть завершён вместе с деревом'
    } finally {
        if ($childPid -gt 0) {
            $leftover = Get-Process -Id $childPid -ErrorAction SilentlyContinue
            if ($leftover) {
                try { Stop-Process -Id $childPid -Force } catch { $null = $_ }
            }
        }
        foreach ($path in @($pidFile, $parentScript)) {
            if (Test-Path -LiteralPath $path) {
                Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            }
        }
    }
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

    $verdictDvhe = Get-LgVideoVerdict (New-DvInfoForTest -DvProfile 5 -ProfileLabel '5' -ContainerKind 'MP4' -CodecTag 'dvhe')
    Assert-Match $verdictDvhe '^OK' 'dvhe + DOVI config должен быть OK'
}

Test-Case 'Get-LgVideoVerdict: MP4 с hev1/hvc1 не подходит для LG' {
    foreach ($tag in @('hev1', 'hvc1')) {
        $verdict = Get-LgVideoVerdict (New-DvInfoForTest -ContainerKind 'MP4' -CodecTag $tag)
        Assert-Match $verdict ("тег '{0}' не подходит" -f $tag) 'вердикт должен называть неподходящий тег'
        Assert-Match $verdict 'remux в MP4' 'вердикт должен предлагать remux'
    }

    $verdict5 = Get-LgVideoVerdict (New-DvInfoForTest -DvProfile 5 -ProfileLabel '5' -ContainerKind 'MP4' -CodecTag 'hev1')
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
    $verdict = Get-LgVideoVerdict (New-DvInfoForTest -DvProfile 7 -ProfileLabel '7' -ContainerKind 'MKV' -CodecTag '')
    Assert-Match $verdict '7 → 8\.1' 'конвертация Profile 7'
    Assert-Match $verdict 'remux в MP4' 'remux в MP4'
}

Test-Case 'Get-LgVideoVerdict: профили вне 5/7/8 явно не поддерживаются LG' {
    foreach ($unsupportedProfile in @(4, 6, 9)) {
        $verdict = Get-LgVideoVerdict (New-DvInfoForTest -DvProfile $unsupportedProfile -ProfileLabel ([string]$unsupportedProfile) -ContainerKind 'MP4' -CodecTag 'dvh1')
        Assert-Match $verdict ("Profile {0} не поддерживается LG" -f $unsupportedProfile) 'вердикт называет неподдерживаемый профиль'
        Assert-Match $verdict 'Profile 5 и 8\.x' 'вердикт перечисляет поддерживаемые профили'
        Assert-Match $verdict 'рекомендуется' 'вердикт содержит рекомендацию'
        Assert-True ($verdict -notmatch '^OK') 'неподдерживаемый профиль не должен получать OK'
    }
}

Test-Case 'Get-LgVideoVerdict: без DV и неполная проверка fallback' {
    $noDv = Get-LgVideoVerdict (New-DvInfoForTest -HasDv $false -DvProfile $null)
    Assert-Match $noDv 'без Dolby Vision' 'вердикт для файла без DV'

    $timeout = Get-LgVideoVerdict (New-DvInfoForTest -HasDv $false -DvProfile $null -CheckIncomplete $true)
    Assert-Match $timeout 'таймаут' 'вердикт должен отличать таймаут проверки'
    Assert-Match $timeout 'не подтверждён' 'DV не подтверждён при таймауте'

    $variants = @(
        @{ Status = 'disabled'; Pattern = 'отключена' }
        @{ Status = 'tool_missing'; Pattern = 'dovi_tool не найден' }
        @{ Status = 'error'; Pattern = 'ошибка проверки' }
        @{ Status = 'unknown'; Pattern = 'не проверен' }
    )
    foreach ($variant in $variants) {
        $verdict = Get-LgVideoVerdict (New-DvInfoForTest -HasDv $false -DvProfile $null -CheckIncomplete $true -DetectionStatus $variant.Status)
        Assert-Match $verdict $variant.Pattern ("вердикт для статуса {0}" -f $variant.Status)
        Assert-True ($verdict -notmatch 'без Dolby Vision') ("неполная проверка ({0}) не должна давать вердикт «без Dolby Vision»" -f $variant.Status)
    }
}

Write-Host ("Итого: PASS {0}, FAIL {1}" -f $script:Passed, $script:Failed)
if ($script:Failed -gt 0) { exit 1 }
