# AGENTS.md

## 1. Назначение проекта

Репозиторий содержит инструменты для подготовки Dolby Vision MKV к воспроизведению на телевизорах LG через MP4: исследовательские материалы и PowerShell/BAT-скрипты, использующие FFmpeg и `dovi_tool`.

Основная цель — lossless-remux видео без перекодирования, с преобразованием Dolby Vision Profile 7 в Profile 8.1 и приведением аудио/субтитров к совместимому с LG webOS виду.

## 2. Структура

- `README.md` — обзор проекта, требования, быстрый старт и примеры запуска.
- `CHANGELOG.md` — история заметных изменений и раздел `Unreleased`.
- `docs/RELEASING.md` — схема версионирования и порядок выпуска релизов.
- `docs/RESEARCH.md` — технические изыскания: профили Dolby Vision, возможности LG, флаги FFmpeg, `dovi_tool`, аудио, субтитры и ограничения.
- `scripts/Common.psm1` — общий модуль helper-функций (поиск инструментов, запуск нативных команд, чтение ffprobe, определение Dolby Vision), подключаемый из обоих скриптов.
- `scripts/Convert-DolbyVisionMp4.ps1` — основной конвертер (PowerShell 5.1+).
- `scripts/Convert-DV.bat` — drag-and-drop обёртка конвертера: несколько файлов/папок, автоматический `-Recurse` для папок, дополнительные параметры через командную строку или `DV_EXTRA_ARGS`, `DV_NO_PAUSE` для отключения паузы.
- `scripts/Get-DolbyVisionInfo.ps1` — read-only инспектор DV/аудио/субтитров (текст и JSON).
- `scripts/Get-DV.bat` — drag-and-drop обёртка инспектора: несколько файлов/папок, автоматический `-Recurse` для папок, дополнительные параметры через командную строку или `DV_EXTRA_ARGS`, `DV_NO_PAUSE` для отключения паузы.
- `scripts/Invoke-DVBatchWrapper.ps1` — общая обёртка BAT-файлов: разбор путей и параметров, поддержка спецсимволов, добавление `-Recurse` без дублирования.
- `tests/Run-AllTests.ps1` — запуск всех Pester-тестов одной командой (поддерживает `-Tag Unit` для быстрых юнит-тестов без FFmpeg).
- `tests/ConvertHelpers.Tests.ps1` — тесты вспомогательных функций конвертера (место на диске, очистка `.dovi_tmp_*`, VFR, preflight, разбор версий и логирование).
- `tests/InspectorHelpers.Tests.ps1` — тесты вспомогательных функций инспектора.
- `tests/FileEncodings.Tests.ps1` — проверка кодировок и переводов строк репозитория (`.ps1`/`.psm1` — UTF-8 with BOM/CRLF, `.bat`/`.cmd` — ASCII/CRLF).
- `tests/TestCommon.psm1` — общие помощники интеграционных Pester-тестов.
- `tests/SyntheticMedia.Tests.ps1` — интеграционные тесты на синтетических медиафайлах (`ffmpeg lavfi`), создаёт и удаляет временные файлы самостоятельно.
- `tests/mocks/` — моки `ffprobe`, `dovi_tool` и `ffmpeg` для DV-сценариев.
- `.gitattributes`, `.editorconfig` — правила окончаний строк, кодировок и отступов; `LICENSE` — лицензия MIT.
- `PSScriptAnalyzerSettings.psd1` — настройки статического анализа для Windows PowerShell 5.1: проверка совместимости синтаксиса, команд и типов, а также прокомментированные исключения стилевых правил.
- `AGENTS.md` — правила работы в репозитории.
- `CONTRIBUTING.md` — краткий порядок участия для контрибьюторов со ссылкой на `AGENTS.md` и командами проверок.
- `SECURITY.md` — правила сообщения об уязвимостях.
- `.github/ISSUE_TEMPLATE/` — шаблоны Issue (ошибка, предложение) и `config.yml` со ссылками на документацию; `.github/pull_request_template.md` — шаблон Pull Request.
- `.github/workflows/release.yml` — сборка архива и публикация GitHub Release по тегу `vX.Y.Z`.

## 3. Runtime и зависимости

- Целевая ОС: Windows 10/11.
- PowerShell 5.1+ (совместимость с Windows PowerShell обязательна).
- FFmpeg 9.x: нужны `ffmpeg.exe`, `ffprobe.exe` и bitstream-фильтр `dovi_rpu`; `dovi_split` не требуется, режим HDR10 fallback не реализован (Issue #12 закрыт как неактуальный).
- `dovi_tool.exe` — для Dolby Vision Profile 7 (преобразование в Profile 8.1), а также опционально для fallback-определения профиля DV в инспекторе.
- `Pester` `6.3.0` — тестовый фреймворк для юнит- и интеграционных тестов; устанавливается из PSGallery.
- `PSScriptAnalyzer` `1.25.0` — только для статического анализа в CI и локальных проверок; устанавливается из PSGallery.
- Внешние библиотеки и пакетные менеджеры в runtime не используются.

## 4. Проверки

В среде WSL проверки запускаются через хостовый `powershell.exe`; Linux-сборка FFmpeg не используется. Перед запуском добавьте в `PATH` папку с хостовыми `ffmpeg.exe`/`ffprobe.exe` версии 9.x (например, `%LOCALAPPDATA%\Microsoft\WinGet\Links`), чтобы интеграционные тесты видели нужный FFmpeg:

```bash
export PATH="/mnt/c/Users/<user>/AppData/Local/Microsoft/WinGet/Links:$PATH"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ./tests/Run-AllTests.ps1
```

```powershell
# Синтаксис PowerShell-скрипта
powershell.exe -NoProfile -Command "$null = [System.Management.Automation.Language.Parser]::ParseFile('scripts\Convert-DolbyVisionMp4.ps1', [ref]$null, [ref]$null)"

# Синтаксис инспектора
powershell.exe -NoProfile -Command "$null = [System.Management.Automation.Language.Parser]::ParseFile('scripts\Get-DolbyVisionInfo.ps1', [ref]$null, [ref]$null)"

# Статический анализ PSScriptAnalyzer (версия 1.25.0)
powershell.exe -NoProfile -Command "Invoke-ScriptAnalyzer -Path .\scripts -Recurse -Settings .\PSScriptAnalyzerSettings.psd1"
powershell.exe -NoProfile -Command "Invoke-ScriptAnalyzer -Path .\tests -Recurse -Settings .\PSScriptAnalyzerSettings.psd1"

# Диагностика окружения без конвертации
.\scripts\Convert-DolbyVisionMp4.ps1 -SelfCheck

# Просмотр команд без запуска конвертации
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "input.mkv" -DryRun

# Проверка файла инспектором
.\scripts\Get-DolbyVisionInfo.ps1 -Path "input.mkv"

# Проверка выходного файла
ffprobe -v error -show_streams -of json "output_dv.mp4"

# Все тесты одной командой
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-AllTests.ps1

# Только быстрые юнит-тесты без FFmpeg
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-AllTests.ps1 -Tag Unit

# Отдельный тестовый файл через Pester
powershell.exe -NoProfile -Command "Import-Module Pester -RequiredVersion 6.3.0; Invoke-Pester .\tests\SyntheticMedia.Tests.ps1 -Output Detailed"
```

Для изменений логики конвертации обязательно проверять:

- Profile 5/8.x: прямой remux в MP4 с тегом `dvh1` и `-strict unofficial`;
- Profile 7: цепочка `ffmpeg -> dovi_tool -m 2 convert --discard -> ffmpeg` с `-bsf:v dovi_rpu=compression=none`;
- проверку свободного места до извлечения HEVC (требуется около двух размеров исходника) с понятной ошибкой «требуется/доступно»;
- очистку промежуточного `source.hevc` сразу после `dovi_tool` и временного каталога в `finally`;
- очистку осиротевших каталогов `.dovi_tmp_*` при старте (старше 24 часов) и по флагу `-CleanTemp`;
- предупреждение при VFR-источнике (`avg_frame_rate` != `r_frame_rate`), где raw HEVC и `-framerate` могут рассинхронизировать таймстемпы;
- аудио: копирование AC3/EAC3/AAC или перекодирование в E-AC3 не более 6 каналов;
- субтитры: перенос всех совместимых текстовых дорожек как `mov_text` с сохранением языка/title/disposition, пропуск PGS с предупреждением, работа `SubtitleTracks`/`SubtitleLanguages`;
- экранирование путей с пробелами и кириллицей;
- удаление временных HEVC-файлов даже при ошибке.

## 5. Инварианты

- Видео не перекодируется: только `-c:v copy` и изменение битстрима/метаданных Dolby Vision.
- Profile 7 конвертируется в Profile 8.1 через `dovi_tool -m 2 convert --discard`.
- Profile 5 не проходит через `dovi_tool` и не теряет DV-метаданные.
- Для Dolby Vision MP4 обязательны `-strict unofficial` и тег `dvh1` (или `dvhe`).
- Для raw HEVC после `dovi_tool` обязателен `-bsf:v dovi_rpu=compression=none`, иначе FFmpeg может не записать конфигурацию Dolby Vision в MP4.
- Аудио для LG: AC3/EAC3/AAC можно копировать; TrueHD/DTS/FLAC и прочее перекодировать в E-AC3 5.1 (максимум 6 каналов).
- `-AudioBitrate` применяется ко всем перекодируемым кодекам (E-AC3, AC3, AAC), валидируется в диапазоне 64–1536 кбит/с; для AC3 значения выше 640 кбит/с отклоняются ошибкой до начала обработки.
- Временные файлы создаются рядом с результатом (или в `-TempDir`) и удаляются в `finally`.
- Перед извлечением HEVC проверяется свободное место в `-TempDir`/папке результата под `source.hevc` + `p81.hevc`; при нехватке конвертация файла не начинается, ошибка содержит требуемый и доступный объём.
- Осиротевшие каталоги `.dovi_tmp_*` старше 24 часов удаляются при старте; `-CleanTemp` удаляет все `.dovi_tmp_*` в целевых папках. Посторонние файлы и каталоги не трогать.
- `source.hevc` удаляется сразу после успешного `dovi_tool`; временный каталог — в `finally`.
- Для VFR-источников (`avg_frame_rate` != `r_frame_rate`) выводится предупреждение о возможном расхождении таймстемпов из-за raw HEVC и `-framerate`.
- В репозиторий не коммитятся медиафайлы, логи, временные HEVC и секреты.
- Комментарии в коде — на русском языке, короткие и по существу: комментируйте назначение основных функций и логических блоков. Описывайте текущую функциональность, а не историю изменений («добавлено», «исправлено», «теперь», «больше не» и т. п.).
- `.ps1` и `.psm1` сохраняются в UTF-8 with BOM и CRLF (требование Windows PowerShell 5.1 для кириллицы); `.bat` и `.cmd` — в ASCII/CRLF. Правила заданы в `.gitattributes` и `.editorconfig`, проверяются `tests/FileEncodings.Tests.ps1`.
- Тесты пишутся на Pester в файлах `tests/*.Tests.ps1`, используют `Should` и теги `Unit`/`Integration`; самодельные `Test-Case`/`Assert-*` не добавляются. Версия Pester `6.3.0` фиксируется в `.github/workflows/ci.yml`, `tests/Run-AllTests.ps1` и `README.md`.
- CI (`.github/workflows/ci.yml`) на `windows-latest` проверяет синтаксис `.ps1` и `.psm1` через PowerShell 5.1 Parser, запускает `PSScriptAnalyzer` зафиксированной версии `1.25.0` с `PSScriptAnalyzerSettings.psd1`, устанавливает Pester `6.3.0`, проверяет кодировки файлов и запускает все тесты на `push` и `pull_request`. Workflow имеет явные права `contents: read`, а внешние actions закреплены по полному commit SHA; `.github/dependabot.yml` обновляет их еженедельно.
- Версия скриптов хранится в `$script:ScriptVersion` в `scripts/Common.psm1` и должна совпадать с тегом релиза `vX.Y.Z` (без префикса `v`) и разделом `## [X.Y.Z]` в `CHANGELOG.md`; версии следуют SemVer, заметные изменения фиксируются в `CHANGELOG.md`, релиз публикуется тегом через `.github/workflows/release.yml` по процессу из `docs/RELEASING.md`.

## 6. Коммиты и ветки

- Работы по Issue всегда ведутся в ветке вида `feature/IssueN`, где `N` — номер Issue. Ветка создаётся до внесения изменений.
- Основная ветка репозитория — `master` (не `main`); глобальная и локальная настройки `init.defaultBranch` должны быть `master`.
- Ветка `master` защищена repository ruleset: прямой push, force-push и удаление запрещены; изменения вносятся только через Pull Request с зелёным CI, актуальной относительно `master` веткой и разрешёнными обсуждениями. Bypass-акторы не настроены.
- Политика merge: разрешён только merge commit; squash и rebase отключены, чтобы сохранять атомарные коммиты PR в истории. Head-ветки PR удаляются автоматически после merge.
- Всегда делать атомарные коммиты: один коммит — одно логическое изменение.
- Префикс сообщения: при наличии Issue — `[Issue XXX] <описание на английском>`, где `XXX` — номер Issue; если Issue нет — `[No Issue] <описание на английском>`.
- Не смешивать в одном коммите документацию, PowerShell-скрипт, BAT-обёртку и инфраструктуру.
- Заголовок Issue и Pull Request должен быть на английском языке, а тело (описание) — на русском языке.
- Не выполнять `git push`, `git reset --hard`, `git clean`, force-push и переписывание истории без явного указания.
- Не коммитить сгенерированные MP4/MKV/HEVC и временные файлы.

## 7. Документация

При изменении поведения скриптов обновлять `README.md`, а при изменении технических выводов или ограничений — `docs/RESEARCH.md`. Документы писать на русском языке.
При изменении пользовательского поведения добавлять запись в раздел `[Unreleased]` файла `CHANGELOG.md`.

## 8. Вопросы и принятие решений

- При неуверенности, неоднозначных требованиях или необходимости выбора между вариантами реализации агент обязан задать вопрос владельцу до внесения изменений и не выбирать самостоятельно.
- Принятые по итогам обсуждения решения фиксировать в документации (`AGENTS.md`, `README.md` или `docs/`).
