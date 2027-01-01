# Изыскания: Dolby Vision MKV → MP4 для LG

Дата фиксации выводов: 2026-12-26.

## 1. Проблема

Встроенный плеер LG webOS воспроизводит Dolby Vision из контейнера MP4/MOV, но не из MKV. Большинство доступных remux-файлов имеют формат MKV и один из профилей Dolby Vision:

- **Profile 5** — streaming, single-layer, цветовое пространство IPTPQc2, без HDR10 fallback;
- **Profile 7** — UHD Blu-ray, dual-layer `BL + EL + RPU` (FEL или MEL), EL может отсутствовать в single-layer вариантах;
- **Profile 8.1 / 8.4** — single-layer, совместим с HDR10 (8.1) или HLG (8.4);
- другие профили (4, 6, 9 и т.п.) для типового сценария LG не актуальны и не поддерживаются LG как Dolby Vision.

LG webOS поддерживает Dolby Vision профилей 5 и 8.x. **Profile 7 телевизор как Dolby Vision не декодирует**, поэтому простой remux MKV → MP4 для таких файлов не даёт DV на LG, а требует преобразования в Profile 8.1. В режиме `Remux` Profile 7 завершается ошибкой до начала обработки файла (без создания `OutDir`, временных каталогов и выходного MP4, в том числе с `-DryRun` и `-SkipVerify`) с рекомендацией использовать `Auto` или `P7ToP81`. Совместимость режима с профилем (`P7ToP81` требует Profile 7) и наличие `dovi_tool` для Profile 7 проверяются до проверки существующего выходного файла, создания каталогов и извлечения HEVC. Профили вне 5/7/8 и файлы DV с неопределённым профилем не считаются совместимыми: конвертер в `Auto`/`Remux` завершает их ошибкой с указанием профиля и рекомендацией, а инспектор выводит явный вердикт о неподдерживаемом профиле.

## 2. Что происходит при разных подходах

### Profile 5 / 8.1 / 8.4

Достаточно lossless remux в MP4:

- видео копируется без перекодирования (`-c:v copy`);
- нужен тег `dvh1` (или `dvhe`);
- нужен `-strict unofficial`, иначе MP4-муксер FFmpeg не запишет `dvcC`/`dvvC` и brand `dby1`;
- `-movflags +faststart` ускоряет старт и перемотку с USB.

### Profile 7

Необходимо:

1. Извлечь HEVC из MKV без перекодирования.
2. Переписать RPU из Profile 7 в Profile 8.1 и отбросить enhancement layer:

```bash
dovi_tool -m 2 convert --discard -i source.hevc -o p81.hevc
```

`-m 2` — преобразование RPU в Profile 8.1-совместимый вариант с удалением luma/chroma mapping для FEL; `--discard` выбрасывает EL. Видео BL не перекодируется. Для LG потеря EL не критична: телевизор всё равно не умеет его использовать.

3. Собрать MP4. Здесь есть важный нюанс: после `dovi_tool` мы имеем raw HEVC без контейнерного DOVI configuration record. Если просто скопировать его в MP4, FFmpeg может не создать `dvcC`/`dvvC`, и LG не увидит Dolby Vision. Решение — bitstream-фильтр `dovi_rpu`:

```bash
ffmpeg -framerate 24000/1001 -i p81.hevc -i source.mkv \
  -map 0:v:0 -map 1:a:0 \
  -c:v copy -tag:v dvh1 -strict unofficial \
  -bsf:v dovi_rpu=compression=none \
  -movflags +faststart out.mp4
```

`dovi_rpu` при отсутствии DOVI configuration record генерирует его по параметрам потока (HDR10/BT.2020/PQ → Profile 8.1, compatibility id 1). `compression=none` отключает сжатие метаданных, чтобы не создавать лишних проблем совместимости.

Альтернатива для старых сборок — `dovi_tool` + внешние муксеры (MP4Box и т.п.), но в рамках этого проекта используется FFmpeg 9.x.

## 3. Ключевые флаги и поведение FFmpeg

| Флаг / фильтр | Зачем нужен |
|---|---|
| `-c:v copy` | Видео не перекодируется, качество и RPU сохраняются. |
| `-strict unofficial` | Разрешает запись `dvcC`/`dvvC` и brand `dby1` в MP4. Без него в логе предупреждение `Not writing 'dvcC'/'dvvC' box. Requires -strict unofficial.` |
| `-tag:v dvh1` | Тег HEVC с Dolby Vision (parameter sets в sample entry). Альтернатива — `dvhe`. Для HEVC без DV нужен `hvc1`. |
| `-movflags +faststart` | Переносит `moov` в начало файла, улучшает старт/перемотку. |
| `-bsf:v dovi_rpu=compression=none` | Генерирует/обновляет DOVI configuration record для raw HEVC после `dovi_tool`. |
| `-bsf:v "dovi_split=bl,dovi_rpu=strip=1"` | HDR10 fallback: оставить base layer без EL/RPU и убрать DV-метаданные. Только для Profile 7/8.1; для Profile 5 не подходит. В конвертере не используется: режим не реализован (Issue #12 закрыт как неактуальный). |
| `-bsf:v hevc_mp4toannexb` | Преобразование HEVC из MP4/MKV в Annex B для `-f hevc` и `dovi_tool`. |
| `-framerate <fps>` | Входная опция raw HEVC demuxer’а: задаёт таймстемпы при сборке MP4 из raw HEVC. Берётся `avg_frame_rate` исходного видео (fallback `r_frame_rate`). |
| `-max_muxing_queue_size 4096` | Запас на очередь муксинга для больших 4K-потоков. |

### Проверка по исходникам FFmpeg (master, 2026)

- `libavformat/movenc.c`: запись `dvcC`/`dvvC` выполняется только при `strict_std_compliance <= FF_COMPLIANCE_UNOFFICIAL`; при наличии DOVI side data добавляется brand `dby1`.
- `libavformat/isom_tags.c` и `movenc.c`: для HEVC в MP4 доступны теги `hev1`, `hvc1`, `dvh1`; `dvh1` обрабатывается отдельно.
- `libavcodec/bsf/dovi_rpu.c`: при отсутствии `AV_PKT_DATA_DOVI_CONF` вызывает `ff_dovi_configure_from_codedpar()`, которая добавляет configuration record; профиль определяется по цветовым параметрам потока (HDR10 → profile 8) или по RPU header.
- `libavcodec/bsf/dovi_split.c`: разделяет Profile 7 на BL/EL/RPU; режим `bl` оставляет только base layer без RPU.
- Документация FFmpeg bitstream filters: `dovi_rpu` (strip/compression), `dovi_split` (bl/bl_rpu/el/el_rpu).

## 4. Аудио для LG

Практичная политика:

- **AC3, EAC3, AAC, MP3** — можно копировать в MP4;
- **TrueHD, DTS/DTS-HD, FLAC, Opus, PCM и т.п.** — перекодировать в **E-AC3** (Dolby Digital Plus), до 6 каналов (5.1), битрейт 640–768 кбит/с;
- нативный энкодер `eac3` в FFmpeg поддерживает максимум 5.1, поэтому 7.1-исходники даунмиксятся в 5.1;
- Atmos-метаданные при перекодировании в E-AC3 штатным энкодером FFmpeg не сохраняются; для LG это обычно приемлемо.

Параметры перекодирования:

```text
-c:a eac3 -b:a 768k -ac 6
```

Для AC3: `-c:a ac3 -b:a 640k -ac 6`. Для AAC: `-c:a aac -b:a 384k -ac 6`. В конвертере `-AudioBitrate` (по умолчанию 768 кбит/с) применяется ко всем перекодируемым кодекам — E-AC3, AC3 и AAC; допустимый диапазон 64–1536 кбит/с, а для AC3 верхний предел — 640 кбит/с.

## 5. Субтитры

- MP4-муксер FFmpeg поддерживает `mov_text` (`tx3g`).
- PGS/HDMV (`hdmv_pgs_subtitle`) в MP4 не муксятся.
- Текстовые `subrip`, `ass`, `ssa`, `mov_text`, `webvtt` можно конвертировать в `mov_text` флагом `-c:s mov_text`; форматирование ASS при этом упрощается.
- Для LG часто надёжнее внешний `.srt` с тем же именем, что и MP4.

## 6. Варианты решения

| Вариант | Суть | Плюсы | Минусы |
|---|---|---|---|
| **A. Быстрый remux** | Только FFmpeg, `-c:v copy` | 1–5 минут, качество 1:1 | Не подходит для Profile 7 как DV |
| **B. FFmpeg + dovi_tool** | P7 → P8.1, совместимое аудио, субтитры | Универсально, видео не перекодируется | Нужен `dovi_tool.exe` и временное место |
| **C. HDR10 fallback** | Убрать DV (`dovi_split` + `dovi_rpu=strip=1`) | Гарантированно играет как HDR10 | Не реализован (Issue #12 закрыт как неактуальный); нет Dolby Vision; для P5 нельзя без перекодирования |
| **D. Полное перекодирование** | `libx265`/`libplacebo` в HDR10/SDR | Совместимость с любым ТВ | Долго, потеря качества, уничтожает RPU |

### A. Быстрый remux

```bat
ffmpeg -hide_banner -i "movie.mkv" ^
  -map 0:v:0 -map 0:a:0? ^
  -c:v copy -c:a copy ^
  -tag:v dvh1 -strict unofficial ^
  -movflags +faststart "movie_dv.mp4"
```

Если аудио несовместимо:

```bat
ffmpeg -hide_banner -i "movie.mkv" ^
  -map 0:v:0 -map 0:a:0? ^
  -c:v copy ^
  -c:a eac3 -b:a 768k -ac 6 ^
  -tag:v dvh1 -strict unofficial ^
  -movflags +faststart "movie_dv.mp4"
```

### B. Ручная цепочка для Profile 7

```bat
ffmpeg -hide_banner -y -i "movie.mkv" -map 0:v:0 -an -sn -dn ^
  -c:v copy -bsf:v hevc_mp4toannexb -f hevc "source.hevc"

dovi_tool -m 2 convert --discard -i "source.hevc" -o "p81.hevc"

ffmpeg -hide_banner -y -framerate 24000/1001 -i "p81.hevc" -i "movie.mkv" ^
  -map 0:v:0 -map 1:a:0 ^
  -c:v copy -tag:v dvh1 -strict unofficial ^
  -bsf:v dovi_rpu=compression=none ^
  -c:a eac3 -b:a 768k -ac 6 ^
  -movflags +faststart "movie_dv.mp4"
```

Автоматизация — `scripts/Convert-DolbyVisionMp4.ps1`.

### C. HDR10 fallback (Profile 7 / 8.1)

Режим не реализован: Issue #12 закрыт как неактуальный, конвертер `dovi_split` не требует. Описание сохранено как техническая справка.

```bat
ffmpeg -hide_banner -i "movie.mkv" ^
  -map 0:v:0 -map 0:a:0? ^
  -c:v copy ^
  -bsf:v "dovi_split=bl,dovi_rpu=strip=1" ^
  -tag:v hvc1 ^
  -c:a eac3 -b:a 768k -ac 6 ^
  -movflags +faststart "movie_hdr10.mp4"
```

Для Profile 5 этот вариант не применять: базовый слой в IPTPQc2, без DV-обработки цвета будут неверными. Нужно либо оставить Profile 5 в MP4 (LG его поддерживает), либо делать полное перекодирование с tone mapping.

## 7. Проверка результата

```powershell
ffprobe -v error -show_streams -of json "movie_dv.mp4"
```

Для предварительной проверки исходных файлов и результатов используется `scripts/Get-DolbyVisionInfo.ps1` (человекочитаемый отчёт или `-Json`).

Признаки корректного файла:

- `codec_name: hevc`;
- `codec_tag_string: dvh1` или `dvhe`;
- в `side_data_list` есть `DOVI configuration record`;
- `dv_profile` = 5 или 8 (для P7 после конвертации — 8, compatibility id 1);
- аудио — `ac3`/`eac3`/`aac`.

### Инспектор и fallback `dovi_tool`

- `dovi_tool` 2.3.5 не принимает MP4/MOV напрямую (`extract-rpu` возвращает `Invalid input file type`), поэтому fallback по RPU для MP4/MOV не используется: инспектор проверяет тег видеопотока и `DOVI configuration record` из `ffprobe`.
- На большом не-DV HEVC MKV (~35 ГиБ) `dovi_tool extract-rpu -l 1` в версии 2.3.5 завершается быстро с `No RPU was found in input file`, но для защиты от долгого сканирования каждый вызов инспектора ограничен таймаутом (по умолчанию 10 секунд, параметр `-DoviTimeoutSeconds`); флаг `-NoDoviTool` полностью отключает fallback.
- Профиль из RPU читается из JSON-вывода `dovi_tool info -f 0` (поле `dovi_profile`), без разбора текстовой сводки.
- Отсутствие RPU подтверждается только сообщением `dovi_tool` `No RPU was found in input file`; отключённый/отсутствующий `dovi_tool`, таймаут, ошибка запуска и неразбираемый JSON считаются неполной проверкой (`DetectionStatus`: `disabled`, `tool_missing`, `timeout`, `error`), а не подтверждённым отсутствием Dolby Vision (`not_found`). Иначе непроверенный файл можно ошибочно remux-ить с тегом `hvc1` без DV-метаданных.
- Если Dolby Vision найден только по RPU (в MKV нет `DOVI configuration record`), при remux в MP4 нужен `-bsf:v dovi_rpu=compression=none`: без него муксер может не записать `dvcC`/`dvvC` и пост-проверка не найдёт configuration record.
- Для LG недостаточно одного профиля DV в MP4: нужен тег `dvh1`/`dvhe` и корректный `DOVI configuration record`. Файлы с `hev1`/`hvc1` и профилем 5/8 (часто встречаются в WEB-DL MP4) требуют remux с `-tag:v dvh1 -strict unofficial`.
- MKV с любым поддерживаемым профилем DV требует remux в MP4; для Profile 7 дополнительно нужна конвертация в 8.1 через `dovi_tool`.
- Поддерживаемые LG профили в выводе и документации: Profile 5 и 8.x; Profile 7 — только после преобразования в 8.1 через `dovi_tool`. Профили вне 5/7/8 (4, 6, 9 и другие) и неопределённый профиль не проходят как совместимые: `Auto`/`Remux` завершают файл ошибкой с профилем и рекомендацией, выходной MP4 не создаётся; пост-проверка также отклоняет неподдерживаемый профиль в результате. В `Remux` Profile 7 отклоняется до обработки файла с предложением `Auto` или `P7ToP81`, не создавая каталогов и выходного MP4.

- Аргументы внешних процессов для `ProcessStartInfo.Arguments` экранируются по правилам Windows CRT/`CommandLineToArgvW`: обратные слэши перед кавычкой удваиваются и кавычка экранируется, завершающие обратные слэши внутри кавычек удваиваются, пустой аргумент передаётся как `""`. Это важно для метаданных субтитров с кавычками, например `title=He said "Hi"`, и путей с завершающим `\`.
- При таймауте `Invoke-Capture` завершает процесс вместе с дочерними процессами через `taskkill /T /F` (в Windows PowerShell/.NET Framework нет `Process.Kill(entireProcessTree)`), затем дожидается закрытия stdout/stderr и возвращает захваченный `StandardError`.

## 8. Ограничения и риски

- Временный HEVC для 4K-фильма занимает десятки гигабайт; одновременно создаются `source.hevc` и `p81.hevc` (около двух размеров исходника). Скрипт создаёт их рядом с результатом (или в `-TempDir`), проверяет свободное место до извлечения HEVC, удаляет `source.hevc` сразу после `dovi_tool`, а весь каталог `.dovi_tmp_*` — в `finally`. Осиротевшие каталоги `.dovi_tmp_*` чистятся при старте (старше 24 часов) или флагом `-CleanTemp`.
- При сборке из raw HEVC таймстемпы задаются через `-framerate`; для типовых CFR-фильмов это точно. Для VFR-источников (`avg_frame_rate` != `r_frame_rate`) возможны расхождения таймстемпов и рассинхронизация — скрипт выводит предупреждение.
- `dovi_tool` не обрабатывает MKV напрямую — нужен промежуточный raw HEVC.
- Проверка на реальном LG обязательна: модели и прошивки webOS могут отличаться поддержкой профилей и аудиокодеков.
- Профили DV вне 5/7/8 (4, 6, 9 и другие) и DV с неопределённым профилем не поддерживаются пайплайном: для них нужен другой исходник или отдельная обработка профиля вне скрипта.
- Временные файлы и медиа не должны попадать в git (см. `.gitignore`).

## 9. Источники

- FFmpeg Bitstream Filters Documentation: <https://ffmpeg.org/ffmpeg-bitstream-filters.html> (`dovi_rpu`, `dovi_split`, `hevc_mp4toannexb`).
- FFmpeg Formats Documentation: <https://ffmpeg.org/ffmpeg-formats.html> (MOV/MP4 muxer, `-strict unofficial`).
- Исходники FFmpeg (master): `libavformat/movenc.c`, `libavformat/isom_tags.c`, `libavcodec/bsf/dovi_rpu.c`, `libavcodec/bsf/dovi_split.c`, `libavcodec/dovi_rpuenc.c`.
- `dovi_tool` README и исходники: <https://github.com/quietvoid/dovi_tool>.
- Wikipedia, Dolby Vision (профили и форматы): <https://en.wikipedia.org/wiki/Dolby_Vision>.
