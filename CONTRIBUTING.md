# Участие в проекте

Спасибо за интерес к проекту. Обязательные правила работы в репозитории собраны в [`AGENTS.md`](AGENTS.md): эта инструкция дополняет их коротким порядком действий для контрибьютора и не заменяет их.

## Перед началом работы

- Прочитайте [`AGENTS.md`](AGENTS.md), [`README.md`](README.md) и при необходимости [`docs/RESEARCH.md`](docs/RESEARCH.md).
- Для изменений создайте ветку от `master` с именем `feature/IssueN` (для исправлений допустимо `fix/IssueN`), где `N` — номер Issue.
- Не выполняйте `git push`, `git reset --hard`, `git clean`, force-push и переписывание истории без явного указания владельца.
- Не коммитьте медиафайлы, логи, временные HEVC и секреты.

## Требования к оформлению

- Заголовок Issue и Pull Request — на английском языке, тело — на русском.
- Коммиты атомарные: один коммит — одно логическое изменение.
- Префикс сообщения коммита: `[Issue NNN] <описание на английском>`, а при отсутствии Issue — `[No Issue] <описание на английском>`.
- Комментарии в коде — на русском языке, короткие, по существу.
- Не смешивайте в одном коммите документацию, PowerShell-скрипт, BAT-обёртку и инфраструктуру.
- Документация обновляется вместе с изменением поведения (`README.md`), технических выводов (`docs/RESEARCH.md`) и правил репозитория (`AGENTS.md`).
- Заметные изменения пользовательского поведения фиксируются в разделе `[Unreleased]` файла `CHANGELOG.md`; при подготовке релиза версия синхронизируется с `scripts/Common.psm1`, `CHANGELOG.md` и тегом по [`docs/RELEASING.md`](docs/RELEASING.md).

## Локальные проверки

Проверки выполняются в Windows PowerShell 5.1+; тесты используют Pester `6.3.0`, для интеграционных тестов нужен FFmpeg 9.x в `PATH`. Установите Pester один раз:

```powershell
powershell.exe -NoProfile -Command "Install-Module -Name Pester -RequiredVersion 6.3.0 -Scope CurrentUser -Force -SkipPublisherCheck"
```

В WSL используйте хостовый `powershell.exe` и FFmpeg 9.x из Windows: Linux-сборка FFmpeg для тестов не подходит. Добавьте в `PATH` папку с хостовыми `ffmpeg.exe`/`ffprobe.exe` (например, `/mnt/c/Users/<user>/AppData/Local/Microsoft/WinGet/Links`) и запускайте команды из репозитория:

```bash
export PATH="/mnt/c/Users/<user>/AppData/Local/Microsoft/WinGet/Links:$PATH"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ./tests/Run-AllTests.ps1
```

```powershell
# Синтаксис
powershell.exe -NoProfile -Command "$null = [System.Management.Automation.Language.Parser]::ParseFile('scripts\Convert-DolbyVisionMp4.ps1', [ref]$null, [ref]$null)"
powershell.exe -NoProfile -Command "$null = [System.Management.Automation.Language.Parser]::ParseFile('scripts\Get-DolbyVisionInfo.ps1', [ref]$null, [ref]$null)"

# Статический анализ (PSScriptAnalyzer 1.25.0)
powershell.exe -NoProfile -Command "Invoke-ScriptAnalyzer -Path .\scripts -Recurse -Settings .\PSScriptAnalyzerSettings.psd1"
powershell.exe -NoProfile -Command "Invoke-ScriptAnalyzer -Path .\tests -Recurse -Settings .\PSScriptAnalyzerSettings.psd1"

# Кодировки и переводы строк (Pester)
powershell.exe -NoProfile -Command "Import-Module Pester -RequiredVersion 6.3.0; Invoke-Pester .\tests\FileEncodings.Tests.ps1"

# Только быстрые юнит-тесты
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-AllTests.ps1 -Tag Unit

# Все тесты
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-AllTests.ps1
```

Для изменений логики конвертации дополнительно проверьте пункты из раздела «Проверки» в `AGENTS.md`: Profile 5/8.x, Profile 7, свободное место, очистку временных файлов, VFR, аудио, субтитры, пути с пробелами и кириллицей.

## Pull Request

- Создавайте PR в `master` из ветки `feature/IssueN`.
- Указывайте связанный Issue в теле PR.
- Дождитесь зелёного CI и разрешите обсуждения.
- В репозитории разрешён только merge commit; squash и rebase отключены.
