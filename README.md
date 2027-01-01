# LG Dolby Vision MKV → MP4 Converter

[![CI](https://github.com/alexey-m-pavlov/lg-dolby-vision-converter/actions/workflows/ci.yml/badge.svg)](https://github.com/alexey-m-pavlov/lg-dolby-vision-converter/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/alexey-m-pavlov/lg-dolby-vision-converter)](https://github.com/alexey-m-pavlov/lg-dolby-vision-converter/releases/latest)

Набор скриптов для подготовки Dolby Vision MKV к воспроизведению на телевизорах LG. Встроенный плеер LG webOS воспроизводит Dolby Vision из MP4/MOV, но обычно не поддерживает DV в MKV и не декодирует dual-layer Profile 7 с UHD Blu-ray.

Скрипты выполняют **lossless-remux видео** (без перекодирования) и при необходимости:

- преобразуют Dolby Vision **Profile 7 → Profile 8.1** через `dovi_tool`;
- оставляют Profile 5 / 8.x без изменений;
- отсекают Dolby Vision профилей вне 5/7/8 и с неопределённым профилем: в `Auto`/`Remux` выводится ошибка с профилем и рекомендацией, выходной MP4 не создаётся;
- переносят все аудиодорожки по умолчанию: совместимое аудио (AC3/EAC3/AAC) копируется, TrueHD/DTS и другое перекодируется в **E-AC3 5.1**; при необходимости можно выбрать конкретные дорожки по ID;
- переносят все совместимые текстовые субтитры как `mov_text` (с выбором по ID/языку; PGS/HDMV и другие растровые форматы пропускаются с предупреждением);
- записывают MP4 с `faststart`, тегом `dvh1` и корректной конфигурацией Dolby Vision;
- после сборки проверяют выходной MP4 через `ffprobe`: видеокодек `hevc`, тег `dvh1`/`dvhe`, наличие `DOVI configuration record`, профиль Dolby Vision (для P7 после `dovi_tool` — 8), количество аудио- и субтитровых дорожек.

Технические подробности и источники: [`docs/RESEARCH.md`](docs/RESEARCH.md).

## Версии и релизы

Стабильные версии публикуются на [странице релизов](https://github.com/alexey-m-pavlov/lg-dolby-vision-converter/releases). Каждый релиз получает тег `vX.Y.Z` по [Semantic Versioning](https://semver.org/lang/ru/) и ZIP-архив `lg-dolby-vision-converter-vX.Y.Z.zip` со скриптами, README, лицензией, историей изменений и документацией. Скачайте архив нужной версии на странице релизов и распакуйте его в отдельную папку.

Текущая версия скриптов — `1.2.0`. Она указывается в логе конвертера, в выводе `-SelfCheck`, в текстовом отчёте и JSON инспектора. История изменений ведётся в [`CHANGELOG.md`](CHANGELOG.md), а порядок подготовки и публикации следующего релиза описан в [`docs/RELEASING.md`](docs/RELEASING.md).

## Требования

- Windows 10/11, Windows PowerShell 5.1+.
- **FFmpeg 9.x** (`ffmpeg.exe` и `ffprobe.exe` в `PATH`) — нужен bitstream-фильтр `dovi_rpu`, а также энкодеры `eac3`, `ac3`, `aac`.
- **`dovi_tool.exe`** — нужен для преобразования Dolby Vision Profile 7 в Profile 8.1, а также для проверки наличия RPU в HEVC MKV без `DOVI configuration record`. Скачать Windows-сборку можно из [GitHub Releases](https://github.com/quietvoid/dovi_tool/releases). Положите `dovi_tool.exe` рядом со скриптом или добавьте в `PATH`. Если `dovi_tool` недоступен или проверка завершилась ошибкой/таймаутом, наличие Dolby Vision не считается подтверждённо отсутствующим: инспектор показывает неполную проверку, а конвертер выводит предупреждение.
- Свободное место на диске для временного HEVC при конвертации Profile 7 (около двух размеров исходного файла: `source.hevc` + `p81.hevc`). Перед извлечением скрипт проверяет свободное место и при нехватке завершает обработку файла с ошибкой, указывая требуемый и доступный объём.

## Быстрый старт

```powershell
# Проверить окружение без обработки файлов
.\scripts\Convert-DolbyVisionMp4.ps1 -SelfCheck

# Один файл, автоматический режим
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv"

# Папка рекурсивно, результаты в отдельную папку
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies" -OutDir "D:\Movies_DV" -Recurse

# Выбрать конкретные аудиодорожки по ID из ffprobe и скопировать их без перекодирования
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -AudioTracks 1,3 -Audio Copy

# Выбрать субтитры по ID и оставить только русские и английские
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -SubtitleTracks 4,5 -SubtitleLanguages rus,eng

# Сначала посмотреть команды без запуска
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -DryRun

# Сохранить полный лог запуска в папку (файл создаётся автоматически)
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -LogDir "D:\Movies\_logs"

# Минимальный вывод в консоль или подробный вывод с командами и версиями
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -Quiet
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -Verbose
```

Или перетащите один или несколько MKV/папок на `scripts\Convert-DV.bat`.

## BAT-обёртки

`scripts\Convert-DV.bat` и `scripts\Get-DV.bat` поддерживают перетаскивание:

- нескольких файлов за один запуск — обрабатываются все перетащенные файлы;
- папок — для них автоматически передаётся `-Recurse`, поэтому вложенные папки тоже обходятся; если `-Recurse` уже указан среди аргументов или в `DV_EXTRA_ARGS`, повторно он не добавляется;
- путей со спецсимволами (`&`, `%`, `!`, `^`, скобки) — аргументы передаются в общий `scripts\Invoke-DVBatchWrapper.ps1` без потери символов.

Дополнительные параметры PowerShell-скриптов можно передать после путей:

```bat
scripts\Convert-DV.bat "D:\Movies\movie.mkv" "D:\Movies\movie2.mkv" -OutDir "D:\Movies_DV" -Audio Copy
scripts\Get-DV.bat "D:\Movies\movie.mkv" "D:\Movies\movie2.mkv" -Json -NoDoviTool
```

Для запуска перетаскиванием (когда пути подставляются Проводником) параметры можно задать через переменную окружения `DV_EXTRA_ARGS`:

```bat
set DV_EXTRA_ARGS=-OutDir "D:\Movies_DV" -Audio Copy -Force
scripts\Convert-DV.bat "D:\Movies\movie.mkv" "D:\Movies\movie2.mkv"

set DV_EXTRA_ARGS=-Json -NoDoviTool
scripts\Get-DV.bat "D:\Movies\movie.mkv" "D:\Movies\movie2.mkv"
```

`Convert-DV.bat` больше не добавляет `-Force` автоматически: существующие результаты пропускаются, а перезапись выполняется только при явной передаче `-Force` (аргументом или через `DV_EXTRA_ARGS`).

Для автоматизации и запуска из других скриптов окно не должно ждать нажатия клавиши: задайте непустую переменную окружения `DV_NO_PAUSE`:

```bat
set DV_NO_PAUSE=1
scripts\Convert-DV.bat "D:\Movies\movie.mkv" -OutDir "D:\Movies_DV" -Audio Copy
scripts\Get-DV.bat "D:\Movies\movie.mkv" -Json -NoDoviTool
```

## Поддерживаемые профили Dolby Vision

LG webOS воспроизводит Dolby Vision **Profile 5** и **Profile 8.x** (например, 8.1). **Profile 7** телевизор напрямую не декодирует, поэтому конвертер преобразует его в Profile 8.1 через `dovi_tool`.

Профили **вне 5/7/8** (4, 6, 9 и другие), а также Dolby Vision с неопределённым профилем не считаются совместимыми с LG. В режимах `Auto` и `Remux` такие файлы не обрабатываются молча: выводится ошибка с указанием профиля, списком поддерживаемых LG профилей и рекомендацией, выходной MP4 не создаётся, а итоговая сводка завершается с ошибкой. В режиме `Remux` Dolby Vision Profile 7 также завершается ошибкой до начала обработки файла (без создания `OutDir`, временных каталогов и выходного MP4, в том числе с `-DryRun` и `-SkipVerify`); в сообщении предлагается `-Mode Auto` или `-Mode P7ToP81`. Совместимость выбранного `-Mode` с профилем и наличие `dovi_tool` для преобразования Profile 7 проверяются до пропуска существующего выходного файла, создания каталогов и извлечения HEVC. Инспектор `Get-DolbyVisionInfo.ps1` для таких файлов выводит вердикт «не поддерживается LG» и соответствующее предупреждение.

## Параметры PowerShell-скрипта

| Параметр | Значение по умолчанию | Описание |
|---|---|---|
| `-Path` | обязательный | Один или несколько MKV-файлов и/или папок с MKV. В PowerShell можно перечислить пути через запятую или передать позиционно. |
| `-OutDir` | рядом с исходником | Папка для результатов; для явно переданного файла добавляется имя его родительской папки, а при обходе папки сохраняются её корень и структура подпапок. Это разводит файлы с одинаковыми именами из разных источников; оставшиеся коллизии итоговых путей обнаруживаются до начала обработки и считаются ошибкой. |
| `-Mode` | `Auto` | `Auto` — P7 конвертировать, P5/P8 remux, профили вне 5/7/8 и неопределённый профиль — ошибка; `Remux` — всегда только remux (P7 и неподдерживаемые профили — ошибка); `P7ToP81` — принудительно P7→8.1. |
| `-Audio` | `Auto` | Режим обработки выбранных дорожек: `Auto`, `Eac3`, `Ac3`, `Aac`, `Copy`. В `Auto` совместимые дорожки копируются, остальные перекодируются в E-AC3. |
| `-AudioTracks` | все дорожки | ID (индексы потоков ffprobe) аудиодорожек для включения в MP4, например `1,2,5`. |
| `-AudioBitrate` | `768` | Битрейт для перекодируемых аудиодорожек (E-AC3, AC3, AAC) в кбит/с. Допустимый диапазон 64–1536; для AC3 допускается не более 640, иначе выводится ошибка до начала обработки. |
| `-VideoTag` | `dvh1` | Тег видеопотока для DV: `dvh1` или `dvhe`. |
| `-SubtitleTracks` | все совместимые | ID (индексы потоков ffprobe) субтитров для включения в MP4, например `4,5`. Явный выбор несовместимого с MP4 формата даёт ошибку. |
| `-SubtitleLanguages` | без фильтра | Фильтр субтитров по языкам (`language` из ffprobe), например `rus,eng`. |
| `-Recurse` | выкл. | Рекурсивный обход папки. |
| `-Force` | выкл. | Перезаписать существующий результат. |
| `-DryRun` | выкл. | Показать команды, ничего не запускать и не изменять файловую систему: `OutDir` и временные каталоги не создаются, осиротевшие `.dovi_tmp_*` не удаляются. Явно указанные `-LogPath`/`-LogDir` создают лог. |
| `-SkipVerify` | выкл. | Отключить пост-проверку выходного MP4 через `ffprobe`. |
| `-TempDir` | папка результата | Куда складывать временные HEVC-файлы. |
| `-CleanTemp` | выкл. | Удалить все осиротевшие каталоги `.dovi_tmp_*` до начала конвертации, включая свежие. Поиск рекурсивный по целевым папкам и папкам временных файлов; символические ссылки и junction не обходятся и не удаляются, активные каталоги других запусков защищены маркером с PID. Без флага при старте удаляются только каталоги старше 24 часов. |
| `-SelfCheck` | выкл. | Показать таблицу проверок окружения и итоговый статус без обработки файлов. |
| `-LogPath` | не задан | Путь к файлу лога текущего запуска. Взаимоисключающий с `-LogDir`. |
| `-LogDir` | не задан | Папка для лога текущего запуска; файл создаётся автоматически с именем `Convert-DolbyVisionMp4_YYYYMMDD_HHMMSS_PID.log`. Взаимоисключающий с `-LogPath`. |
| `-Quiet` | выкл. | Минимальный вывод в консоль: только ошибки, предупреждения и итоговая сводка. Этапы и команды при этом всё равно пишутся в лог, если задан `-LogDir`/`-LogPath`. |
| `-Verbose` | выкл. | Подробный вывод в консоль: параметры запуска, версии инструментов и команды внешних инструментов. Стандартный общий параметр PowerShell. |

## Проверка окружения

Перед обработкой файлов скрипт выполняет общий preflight и при отсутствии обязательного компонента завершается с ошибкой до начала конвертации. Проверяются:

- наличие и версия `ffmpeg` и `ffprobe` (требуется 9.x);
- bitstream-фильтр `dovi_rpu`;
- энкодеры `eac3`, `ac3`, `aac`;
- наличие и версия `dovi_tool` (предупреждение, если его нет: он нужен только для Profile 7).

Для диагностики без конвертации используйте `-SelfCheck`:

```powershell
.\scripts\Convert-DolbyVisionMp4.ps1 -SelfCheck
```

Пример вывода:

```text
Проверка окружения:
Компонент          Статус Детали
------------------ ------ ----------------------------------------------
ffmpeg             OK     9.1 (C:\Tools\ffmpeg\bin\ffmpeg.exe)
ffprobe            OK     9.1 (C:\Tools\ffmpeg\bin\ffprobe.exe)
BSF dovi_rpu       OK     доступен
Энкодер eac3       OK     доступен
Энкодер ac3        OK     доступен
Энкодер aac        OK     доступен
dovi_tool          OK     2.3.5 (C:\Tools\dovi_tool.exe)

Итог: OK — все обязательные компоненты доступны.
```

При отсутствии обязательного компонента строка получает статус `FAIL`, в итоге выводится `FAIL`, а код возврата равен `1` (в том числе при обычной конвертации). Предупреждение `WARN` (например, отсутствие `dovi_tool`) не блокирует обработку Profile 5/8.x и не меняет успешный код возврата.

## Этапы, логирование и режимы вывода

Во время обработки каждого файла в консоли отображаются этапы:

- для Profile 7: `Извлечение HEVC` → `dovi_tool: Profile 7 -> Profile 8.1` → `Сборка MP4` → `Проверка результата`;
- для Profile 5/8.x и обычного HEVC: `Сборка MP4` → `Проверка результата`.

Если задан `-LogPath <файл>` или `-LogDir <папка>`, скрипт ведёт лог текущего запуска. В него записываются:

- дата запуска, командная строка, значения параметров и окружение PowerShell;
- версии и пути `ffmpeg`, `ffprobe` и `dovi_tool` из preflight;
- по каждому файлу — этапы, команды внешних инструментов и их полный вывод, сводка по выбранным дорожкам, результат проверки и итог (включая пропуск существующего файла и ошибки);
- итоговая сводка запуска (`успешно / пропущено / ошибок`) и путь к логу. Пропуском считаются существующие результаты без `-Force` и файлы в режиме `-DryRun`; ошибки включают в себя конфликты итоговых путей.

Лог пишется построчно с отметками времени. При ошибке на любом этапе (включая ошибку внешней команды или провал пост-проверки) лог не удаляется, поэтому в нём остаются команда, её вывод и текст ошибки. Если внешняя команда завершилась с ошибкой, в текст исключения добавляются последние строки её stderr — даже в режиме `-Quiet` и без лога. Ошибки чтения `ffprobe` и fallback-проверки `dovi_tool` также показывают stderr инструмента. Одновременно указывать `-LogPath` и `-LogDir` нельзя. Если логирование не задано, лог-файл не создаётся.

Логи не коммитятся в репозиторий: расширение `*.log` и папка `logs/` исключены в `.gitignore`.

Режимы вывода:

- обычный — этапы, сводка по дорожкам, вывод инструментов, предупреждения и итог;
- `-Quiet` — только ошибки, предупреждения и итоговая сводка (лог при этом остаётся полным);
- `-Verbose` — дополнительно параметры запуска, версии инструментов и команды внешних инструментов.

## Режимы работы

### Auto (рекомендуется)

- **Profile 5 / 8.1 / 8.4** — прямой remux в MP4: быстро, качество 1:1.
- **Profile 7** — извлечение HEVC, `dovi_tool -m 2 convert --discard` (EL отбрасывается, RPU переписывается в Profile 8.1), сборка MP4 с `-bsf:v dovi_rpu=compression=none` и `-strict unofficial`.
- **Без Dolby Vision** — обычный remux HEVC в MP4 с тегом `hvc1` (только при подтверждённом отсутствии DV; при неполной проверке выводится предупреждение, а в сводке указывается «не проверено»).
- **Dolby Vision только по RPU без `DOVI configuration record`** — remux в MP4 добавляет `-bsf:v dovi_rpu=compression=none`, чтобы сформировать корректную запись конфигурации Dolby Vision.

### Remux

Только `ffmpeg -c:v copy`. Подходит для Profile 5/8.x и HDR10. Для Dolby Vision Profile 7 завершается ошибкой до начала обработки файла (без создания каталогов и выходного MP4, в том числе с `-DryRun` и `-SkipVerify`): используйте `-Mode Auto` или `-Mode P7ToP81`.

### P7ToP81

Принудительная конвертация Profile 7 → 8.1. Если профиль не 7 или отсутствует `dovi_tool`, скрипт завершится с ошибкой до проверки существующего результата, создания каталогов и извлечения HEVC. В режиме `Auto` отсутствие `dovi_tool` для Profile 7 также приводит к ошибке на том же этапе.

## Временные файлы и VFR

Для Profile 7 одновременно нужны `source.hevc` и `p81.hevc`, поэтому перед извлечением HEVC проверяется свободное место в `-TempDir` или папке результата. Требуемый объём оценивается как два размера исходного файла; при нехватке выводится ошибка с требуемым и доступным объёмом, конвертация файла не начинается.

Промежуточный `source.hevc` удаляется сразу после успешного `dovi_tool`, а весь временный каталог `.dovi_tmp_*` — в `finally` даже при ошибке. При старте скрипт рекурсивно очищает осиротевшие каталоги `.dovi_tmp_*` старше 24 часов в целевых папках и папках временных файлов (включая вложенные папки при сохранении структуры `-OutDir`); флаг `-CleanTemp` удаляет их все, включая свежие. Символические ссылки, junction и другие reparse points не обходятся и не удаляются, а активные временные каталоги других запусков защищены маркером `.dovi_active` с PID и временем старта процесса. В режиме `-DryRun` очистка не выполняется, а недостаток свободного места не проверяется.

Итоговый MP4 собирается во временный файл `*.tmp.mp4` в той же папке (на том же томе) и заменяет итоговый файл атомарно только после успешной пост-проверки. При ошибке ffmpeg или проверки временный файл удаляется, а существующий итоговый файл (в том числе при `-Force`) остаётся нетронутым.

Если у исходного видео `avg_frame_rate` отличается от `r_frame_rate` (признак VFR), выводится предупреждение: сборка из raw HEVC с `-framerate` может дать расхождение таймстемпов и рассинхронизацию. Для типовых CFR-фильмов это не проблема.

## Проверка результата

После успешной сборки конвертер автоматически запускает `ffprobe -show_streams -show_format -of json` и проверяет выходной файл:

- видео осталось `hevc`;
- для Dolby Vision тег видеопотока равен `dvh1` или `dvhe` (и совпадает с `-VideoTag`);
- в `side_data_list` присутствует `DOVI configuration record`;
- для Profile 7 после `dovi_tool` профиль в записи Dolby Vision равен `8`;
- для Profile 5/8.x профиль в записи Dolby Vision равен `5` или `8` (неподдерживаемый профиль в результате считается ошибкой);
- число аудиодорожек и субтитров совпадает с ожидаемым (выбранным для переноса).

При критическом несоответствии (или если `ffprobe` не смог прочитать результат) временный выходной файл удаляется, а файл считается ошибочным: в итоговой сводке увеличивается число ошибок, скрипт завершается с кодом `1`; прежний итоговый файл, если он был, сохраняется. При успехе в выводе появляется строка `Проверка: OK (...)` с фактическими параметрами.

Проверку можно отключить флагом `-SkipVerify`:

```powershell
.\scripts\Convert-DolbyVisionMp4.ps1 -Path "D:\Movies\movie.mkv" -SkipVerify
```

Ручная проверка (например, при `-SkipVerify`):

```powershell
ffprobe -v error -show_streams -of json "movie_dv.mp4"
```

Ожидаемые признаки:

- видео: `codec_name: hevc`, `codec_tag_string: dvh1` (или `dvhe`);
- в `side_data_list`: `DOVI configuration record`, для P7 после конвертации `dv_profile: 8`;
- аудио: `eac3`/`ac3`/`aac`, если исходное аудио было несовместимым.

На LG файл должен запускаться с логотипом Dolby Vision; проверьте звук, переключение дорожек/субтитров и перемотку.

## Инспектор файлов

Скрипт `scripts\Get-DolbyVisionInfo.ps1` только читает метаданные и показывает:

- наличие и профиль Dolby Vision, level, флаги BL/EL/RPU, HDR10-совместимость, состояние `DOVI configuration record` и тег видеопотока;
- параметры видео, цвет и HDR10-метаданные;
- вердикт для LG webOS с учётом контейнера: MKV с DV требует remux в MP4, Profile 7 — конвертации в 8.1, профили вне 5/7/8 явно помечаются как не поддерживаемые LG с рекомендацией, а для MP4/MOV проверяются тег `dvh1`/`dvhe` и корректность `DOVI configuration record` (например, `hev1`/`hvc1` при наличии профиля DV помечается как неподходящий тег);
- в отчёте указываются поддерживаемые LG профили: Profile 5 и 8.x, Profile 7 — после преобразования в 8.1;
- аудиодорожки: ID ffprobe и `a:N`, язык, title/описание, формат, каналы, частоту, битрейт, default/forced и действие при конвертации;
- субтитры: ID, язык, описание, формат, default/forced и совместимость с MP4;
- главы, вложения, количество видеопотоков и сводку по нескольким файлам.

Fallback-определение профиля через `dovi_tool` выполняется только для HEVC в MKV и отсутствующей записи `DOVI configuration record`; каждый вызов ограничен таймаутом (`-DoviTimeoutSeconds`, по умолчанию 10 секунд), а `-NoDoviTool` полностью отключает запуск `dovi_tool`. Для MP4/MOV fallback не запускается: проверяются тег и `DOVI configuration record` из `ffprobe`.

В JSON и внутреннем результате инспекции есть явный статус определения DV `DetectionStatus`: `found` (найден), `not_found` (подтверждённо отсутствует), `disabled` (проверка отключена `-NoDoviTool`), `tool_missing` (нет `dovi_tool`), `error` (ошибка `dovi_tool` или разбора), `timeout` (таймаут) и `unknown`. Для статусов `disabled`, `tool_missing`, `error`, `timeout` и `unknown` выставляется `CheckIncomplete = true`, вердикт инспектора не утверждает «без Dolby Vision», а в предупреждениях указывается, что проверка неполная. При `-NoDoviTool` инспектор по-прежнему показывает метаданные из `ffprobe`, но не делает вывод об отсутствии DV.

```powershell
# Один файл
.\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies\movie.mkv"

# Папка рекурсивно
.\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies" -Recurse

# Быстро, без запуска dovi_tool
.\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies" -Recurse -NoDoviTool

# Изменить таймаут fallback (секунды, по умолчанию 10)
.\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies\movie.mkv" -DoviTimeoutSeconds 5

# Машинно-читаемый вывод
.\scripts\Get-DolbyVisionInfo.ps1 -Path "D:\Movies\movie.mkv" -Json
```

При запуске из `cmd.exe` указывайте `-File`, иначе Windows PowerShell может разбить путь с пробелами:

```bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\scripts\Get-DolbyVisionInfo.ps1" -Path "D:\Movies\movie.mkv"
```

Также можно перетащить один или несколько MKV/MP4-файлов или папок на `scripts\Get-DV.bat` (для папок автоматически добавляется `-Recurse`, дополнительные параметры передаются так же, как у `Convert-DV.bat`).

## Ограничения

- Profile 7 FEL: enhancement layer отбрасывается; телевизор LG всё равно не умеет его декодировать.
- Profile 5 нельзя «освобождать» от DV простым strip — цвета станут неверными (IPTPQc2). Для LG оставляем Profile 5 в MP4.
- PGS/HDMV и другие растровые субтитры в MP4 не поддерживаются: конвертер пропускает их с предупреждением. Используйте внешний SRT или конвертируйте текст заранее.
- Режим HDR10 fallback (`dovi_split` + `dovi_rpu=strip=1`) в конвертере не реализован: Issue #12 закрыт как неактуальный; техническое описание сохранено в [`docs/RESEARCH.md`](docs/RESEARCH.md).
- VFR-источники: при сборке из raw HEVC с `-framerate` возможны расхождения таймстемпов и рассинхронизация; скрипт выводит предупреждение, если `avg_frame_rate` и `r_frame_rate` различаются.
- Видео никогда не перекодируется. Полное перекодирование в HDR10/SDR требуется только для несовместимых источников и описано как отдельный тяжёлый вариант.
- Dolby Vision Profile 5 и 8.x поддерживаются LG; Profile 7 преобразуется в 8.1. Профили вне 5/7/8 (4, 6, 9 и другие) и неопределённый профиль не обрабатываются как совместимые: конвертер завершает файл с ошибкой и рекомендацией, инспектор помечает файл как не поддерживаемый LG.

## Лицензия

Проект распространяется под лицензией [MIT](LICENSE).

## Разработка

Порядок участия и команды проверок кратко собраны в [`CONTRIBUTING.md`](CONTRIBUTING.md); обязательные правила — в [`AGENTS.md`](AGENTS.md). О проблемах безопасности сообщайте по правилам [`SECURITY.md`](SECURITY.md), не через публичный Issue.

Работы по GitHub Issue ведутся в отдельной ветке вида `feature/IssueN`, где `N` — номер Issue.

Основная ветка репозитория — `master` (не `main`); на неё ссылаются CI, ruleset и документация. Чтобы локальные настройки Git не расходились с этим соглашением, `init.defaultBranch` должен быть `master`:

```powershell
git config --global init.defaultBranch master
git config --local init.defaultBranch master
```

Ветка `master` защищена repository ruleset: прямой push, force-push и удаление запрещены. Изменения вносятся только через Pull Request с зелёным CI, актуальной веткой и разрешёнными обсуждениями. Разрешён только merge commit (squash и rebase отключены) для сохранения атомарных коммитов; head-ветка PR удаляется автоматически после merge.

Заголовок Issue и Pull Request должен быть на английском языке, а тело (описание) — на русском языке.

Для локального клона рекомендуется один раз включить безопасные настройки Git:

```powershell
# Удалять локальные ссылки на ветки, которых уже нет в remote
git config --local fetch.prune true

# Разрешать pull только fast-forward (без лишних merge-коммитов)
git config --local pull.ff only

# Повторно использовать ранее разрешённые конфликты (rerere)
git config --local rerere.enabled true
```

- `fetch.prune true` — при `git fetch` автоматически удаляет устаревшие remote-tracking ветки, например head-ветки PR, удалённые после merge, чтобы локальный список веток не разрастался.
- `pull.ff only` — `git pull` не создаёт merge-коммиты при расхождении веток, а завершается ошибкой; это согласуется с политикой атомарных коммитов и merge commit только через Pull Request. При необходимости обновить ветку используйте `git rebase` или явный merge, а не автоматический merge от `pull`.
- `rerere.enabled true` — Git запоминает, как был разрешён конфликт, и автоматически применяет то же разрешение при повторении (например, при rebase или переносе ветки), что экономит время и снижает риск ошибок.

Эти настройки локальные (`--local`), не меняют глобальную конфигурацию и не требуют правок существующих настроек Git.

Форматирование, отступы и окончания строк заданы в [`.editorconfig`](.editorconfig) и [`.gitattributes`](.gitattributes): `.ps1` — UTF-8 with BOM/CRLF, `.bat` и `.cmd` — ASCII/CRLF, остальные текстовые файлы — UTF-8/LF.

Тесты написаны на Pester. Для запуска используется Windows PowerShell 5.1+, зафиксированная версия Pester `6.3.0` и FFmpeg 9.x в `PATH` для интеграционных тестов. Pester устанавливается один раз:

```powershell
powershell.exe -NoProfile -Command "Install-Module -Name Pester -RequiredVersion 6.3.0 -Scope CurrentUser -Force -SkipPublisherCheck"
```

Все тесты запускаются одной командой:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-AllTests.ps1
```

Можно запускать только быстрые юнит-тесты без FFmpeg или отдельный файл Pester:

```powershell
# Только Unit-тесты (без интеграционных сценариев с FFmpeg)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-AllTests.ps1 -Tag Unit

# Один тестовый файл напрямую через Pester
powershell.exe -NoProfile -Command "Import-Module Pester -RequiredVersion 6.3.0; Invoke-Pester .\tests\InspectorHelpers.Tests.ps1 -Output Detailed"
```

Тестовые файлы:

- `tests/ConvertHelpers.Tests.ps1` — вспомогательные функции конвертера (проверка места, очистка `.dovi_tmp_*`, VFR, preflight, версии и логирование);
- `tests/InspectorHelpers.Tests.ps1` — вспомогательные функции инспектора (JSON `dovi_tool`, таймаут, теги и вердикты MKV/MP4);
- `tests/SyntheticMedia.Tests.ps1` — интеграционные тесты на синтетических медиафайлах;
- `tests/FileEncodings.Tests.ps1` — проверка кодировок и переводов строк репозитория;
- `tests/TestCommon.psm1` — общие помощники интеграционных тестов.

`SyntheticMedia.Tests.ps1` сам создаёт через `ffmpeg lavfi` временные MKV с несколькими аудиодорожками и текстовыми субтитрами и проверяет: конвертацию совместимого и несовместимого аудио, перенос субтитров, файл без Dolby Vision, `-DryRun`, `-AudioTracks`, JSON-вывод инспектора, пути с пробелами и кириллицей, неверные ID и ошибки чтения, обработку нескольких файлов и папок с `-Recurse`, логирование через `-LogDir`/`-LogPath` (включая сохранение команды и вывода при ошибке), режимы `-Quiet`/`-Verbose` и этапы обработки, а также запуск `Convert-DV.bat` и `Get-DV.bat` через `cmd.exe` с несколькими файлами, папками, `DV_EXTRA_ARGS`, путями со спецсимволами, явным `-Recurse` без дублирования, `DV_NO_PAUSE` и без автоматического `-Force`. DV-сценарии Profile 7/8 проверяются через моки `ffprobe`, `dovi_tool` и `ffmpeg` из `tests/mocks/`. Временные файлы удаляются автоматически; сгенерированные медиафайлы в репозиторий не коммитятся.

`FileEncodings.Tests.ps1` проверяет, что все `.ps1` и `.psm1` сохранены в UTF-8 with BOM с переводами строк CRLF, а `.bat` и `.cmd` — в ASCII с CRLF.

Статический анализ PowerShell-скриптов выполняется через `PSScriptAnalyzer` с настройками из [`PSScriptAnalyzerSettings.psd1`](PSScriptAnalyzerSettings.psd1): проверяется совместимость с Windows PowerShell 5.1, а часть стилевых правил исключена с комментариями в файле настроек. В CI используется зафиксированная версия `PSScriptAnalyzer` `1.25.0`:

```powershell
# Установить зафиксированную версию анализатора (один раз)
powershell.exe -NoProfile -Command "Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser -Force"

# Проверить скрипты и тесты
powershell.exe -NoProfile -Command "Invoke-ScriptAnalyzer -Path .\scripts -Recurse -Settings .\PSScriptAnalyzerSettings.psd1"
powershell.exe -NoProfile -Command "Invoke-ScriptAnalyzer -Path .\tests -Recurse -Settings .\PSScriptAnalyzerSettings.psd1"
```

### CI

Workflow [`.github/workflows/ci.yml`](.github/workflows/ci.yml) запускается на `windows-latest` для `push` в `master` и для `pull_request` в `master`, поэтому один и тот же commit в PR не запускает CI дважды. Для PR-запусков настроен `concurrency` с отменой устаревших запусков, а на job установлен `timeout-minutes: 30`. Workflow использует Windows PowerShell 5.1, проверяет синтаксис всех `.ps1` и `.psm1` через PowerShell Parser, запускает `PSScriptAnalyzer` с настройками из `PSScriptAnalyzerSettings.psd1`, устанавливает зафиксированную версию Pester, проверяет кодировки и переводы строк файлов, наличие FFmpeg 9.x и запускает `tests/Run-AllTests.ps1`. Ошибки синтаксиса, статического анализа, кодировки или тестов блокируют Pull Request; статус последнего запуска отображается бейджем в начале README.

Версия `PSScriptAnalyzer` в CI зафиксирована: `1.25.0`. Если в окружении раннера нет нужной версии, workflow устанавливает её из PSGallery. Для обновления версии нужно одновременно изменить `$pinnedPssaVersion` в `.github/workflows/ci.yml` и версию в этом разделе `README.md`, после чего открыть PR и убедиться, что CI прошёл.

Версия Pester в CI зафиксирована: `6.3.0`. Если в окружении раннера нет нужной версии, workflow устанавливает её из PSGallery. Для обновления версии нужно одновременно изменить `PESTER_VERSION` в `.github/workflows/ci.yml`, константу `$pinnedPesterVersion` в `tests/Run-AllTests.ps1` и версию в этом разделе `README.md`, после чего открыть PR и убедиться, что CI прошёл.

Версия FFmpeg в CI зафиксирована: `9.1.0`. Если в окружении раннера нет подходящей версии, workflow устанавливает её через Chocolatey командой с `--version=9.1.0`, а затем проверяет версию. Для обновления FFmpeg нужно одновременно изменить `$pinnedFfmpegVersion` и `$pinnedFfmpegPattern` в `.github/workflows/ci.yml`, а также версию в этом разделе `README.md`, после чего открыть PR и убедиться, что CI прошёл на новой версии.

### Релизы

Workflow [`.github/workflows/release.yml`](.github/workflows/release.yml) запускается при push тега вида `vX.Y.Z`. Он проверяет, что тег соответствует SemVer, совпадает с `$script:ScriptVersion` в `scripts/Common.psm1` и что в `CHANGELOG.md` есть раздел для этой версии с датой, затем собирает архив `lg-dolby-vision-converter-vX.Y.Z.zip` и публикует GitHub Release с заметками из `CHANGELOG.md`. Workflow имеет право `contents: write`, а `actions/checkout` закреплён по полному commit SHA.

Workflow имеет явные минимальные права (`permissions: contents: read`), а используемые actions закреплены по полному commit SHA. В настройках репозитория разрешён только allowlist actions и требуется закрепление по SHA; файл [`.github/dependabot.yml`](.github/dependabot.yml) еженедельно проверяет обновления `github-actions`.

## Структура репозитория

```text
.
├── .editorconfig
├── .gitattributes
├── .github/
│   ├── ISSUE_TEMPLATE/
│   │   ├── bug_report.yml
│   │   ├── config.yml
│   │   └── feature_request.yml
│   ├── dependabot.yml
│   ├── pull_request_template.md
│   └── workflows/
│       ├── ci.yml
│       └── release.yml
├── AGENTS.md
├── CHANGELOG.md
├── CONTRIBUTING.md
├── LICENSE
├── PSScriptAnalyzerSettings.psd1
├── README.md
├── SECURITY.md
├── docs/
│   ├── RELEASING.md
│   └── RESEARCH.md
├── scripts/
│   ├── Common.psm1
│   ├── Convert-DolbyVisionMp4.ps1
│   ├── Convert-DV.bat
│   ├── Get-DolbyVisionInfo.ps1
│   ├── Get-DV.bat
│   └── Invoke-DVBatchWrapper.ps1
└── tests/
    ├── ConvertHelpers.Tests.ps1
    ├── FileEncodings.Tests.ps1
    ├── InspectorHelpers.Tests.ps1
    ├── Run-AllTests.ps1
    ├── SyntheticMedia.Tests.ps1
    ├── TestCommon.psm1
    └── mocks/
        ├── dovi_tool/
        ├── ffmpeg/
        └── ffprobe/
```
