# Выпуск релизов

Проект использует [Semantic Versioning](https://semver.org/lang/ru/) (`MAJOR.MINOR.PATCH`) и теги вида `vX.Y.Z`. История заметных изменений ведётся в [`CHANGELOG.md`](../CHANGELOG.md).

## Схема версионирования

- `MAJOR` — несовместимые изменения поведения скриптов, параметров командной строки или формата вывода.
- `MINOR` — новая совместимая функциональность, параметры или форматы отчёта.
- `PATCH` — исправления ошибок, обновления документации и внутренних проверок без изменения пользовательского контракта.

Версия скриптов хранится в одном месте — переменная `$script:ScriptVersion` в [`scripts/Common.psm1`](../scripts/Common.psm1). Она выводится в логе конвертера, в `-SelfCheck`, в текстовом отчёте и JSON инспектора. Тег релиза содержит префикс `v`, а версия в скрипте и `CHANGELOG.md` — без него (например, тег `v1.0.0` и версия `1.0.0`).

## Подготовка следующего релиза

1. Создайте ветку `feature/IssueN` от актуального `master`.
2. В `scripts/Common.psm1` обновите `$script:ScriptVersion`.
3. В `CHANGELOG.md` перенесите накопленные пункты из `## [Unreleased]` в новый раздел `## [X.Y.Z] - YYYY-MM-DD`, оставив `## [Unreleased]` пустым.
4. При необходимости обновите `README.md` и `docs/RESEARCH.md`.
5. Откройте Pull Request, дождитесь зелёного CI и выполните merge в `master`.
6. На коммите из `master` создайте аннотированный тег и отправьте его:

   ```powershell
   git tag -a vX.Y.Z -m "Release vX.Y.Z"
   git push origin vX.Y.Z
   ```

7. Workflow [`.github/workflows/release.yml`](../.github/workflows/release.yml) проверит соответствие тега, версии в `scripts/Common.psm1` и раздела в `CHANGELOG.md`, соберёт архив и опубликует GitHub Release.
8. Убедитесь, что workflow завершился успешно, а в релизе доступен архив и заметки из раздела `CHANGELOG.md`.

## Состав релиза

К релизу прикладывается архив `lg-dolby-vision-converter-vX.Y.Z.zip`, внутри которого:

- `scripts/` — PowerShell-скрипты, BAT-обёртки и `Common.psm1`;
- `README.md`, `LICENSE`, `CHANGELOG.md`;
- `docs/` — техническая документация.

Заметки о релизе формируются из соответствующего раздела `CHANGELOG.md`. Пользователь может скачать зафиксированную версию скриптов со страницы [GitHub Releases](https://github.com/alexey-m-pavlov/lg-dolby-vision-converter/releases).

## Первый релиз

Первый версионированный релиз — `v1.0.0` с датой `2026-12-31`. Он публикуется после merge изменений по Issue #38 в `master` и отправки тега `v1.0.0`.
