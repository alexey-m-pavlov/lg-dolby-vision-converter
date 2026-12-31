# История изменений

Все заметные изменения проекта фиксируются в этом файле. Формат основан на [Keep a Changelog](https://keepachangelog.com/ru/1.0.0/), версии следуют [Semantic Versioning](https://semver.org/lang/ru/).

## [Unreleased]

### Исправлено

- Определение Dolby Vision (`Common.psm1`, инспектор и конвертер): введён явный статус `DetectionStatus` (`found`, `not_found`, `disabled`, `tool_missing`, `error`, `timeout`, `unknown`); отключённая, отсутствующая или неудачная проверка через `dovi_tool` больше не считается подтверждённым отсутствием DV. Инспектор не пишет «без Dolby Vision» при неполной проверке и показывает предупреждение, конвертер выводит предупреждение и не выдаёт файл за гарантированно не-DV.
- Конвертер `Convert-DolbyVisionMp4.ps1`: для Dolby Vision, найденного только по RPU без `DOVI configuration record`, при remux добавляется `-bsf:v dovi_rpu=compression=none`, чтобы в MP4 была записана корректная конфигурация Dolby Vision.
- Конвертер `Convert-DolbyVisionMp4.ps1`: `-DryRun` больше не изменяет файловую систему — не создаёт `OutDir` и временные каталоги и не удаляет осиротевшие `.dovi_tmp_*`; явно запрошенные `-LogPath`/`-LogDir` по-прежнему создают лог.
- Конвертер `Convert-DolbyVisionMp4.ps1`: `-Mode Remux` для Dolby Vision Profile 7 теперь завершается ошибкой до начала обработки файла (без создания `OutDir`, временных каталогов и выходного MP4, в том числе с `-DryRun` и `-SkipVerify`) и предлагает использовать `Auto` или `P7ToP81`; противоречивое предупреждение удалено.
- Конвертер `Convert-DolbyVisionMp4.ps1`: MP4 пишется во временный файл `*.tmp.mp4` рядом с результатом и атомарно заменяет итоговый только после успешной пост-проверки; при ошибке ffmpeg или проверки временный файл удаляется, а прежний результат с `-Force` сохраняется.

## [1.0.0] - 2026-12-31

Первый версионированный релиз.

### Добавлено

- Конвертер `Convert-DolbyVisionMp4.ps1`: lossless-remux Dolby Vision MKV в MP4 для LG webOS, преобразование Profile 7 в Profile 8.1 через `dovi_tool`, прямой remux Profile 5/8.x, обработка аудио и текстовых субтитров, пост-проверка результата через `ffprobe`.
- Предварительная проверка окружения и режим `-SelfCheck`, проверка свободного места и очистка временных HEVC-файлов, предупреждение для VFR-источников.
- Логирование запуска в `-LogDir`/`-LogPath`, режимы вывода `-Quiet`/`-Verbose`, интерактивные BAT-обёртки `Convert-DV.bat` и `Get-DV.bat`.
- Инспектор `Get-DolbyVisionInfo.ps1` с текстовым и JSON-выводом, оценкой совместимости с LG webOS и опциональным fallback-определением профиля через `dovi_tool`.
- Общий модуль `Common.psm1`, автотесты на вспомогательные функции и синтетические медиафайлы, моки внешних инструментов.
- CI для Windows PowerShell 5.1: проверка синтаксиса, `PSScriptAnalyzer`, кодировок и всех тестов.
- Документация `README.md`, `docs/RESEARCH.md`, `CONTRIBUTING.md`, `SECURITY.md`, шаблоны Issue и Pull Request.
- Версия скриптов `1.0.0` в логе конвертера, `-SelfCheck` и выводе инспектора, а также автоматическая сборка архива и GitHub Release по тегу `vX.Y.Z`.
