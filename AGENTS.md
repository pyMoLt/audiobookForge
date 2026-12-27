# AudiobookForge — Project Guide for Coding Agents

This file holds standing conventions, build/test commands, and invariants for the `AudiobookForge` repository.

## Build, Test & Release Commands

All commands run from the `AudiobookForge` repository root:

- **Regenerate Xcode project** (after adding/removing/renaming source files or bumping version in `Project.swift`):
  ```bash
  tuist generate --no-open
  ```
- **Run full unit test suite** (non-interactive):
  ```bash
  xcodebuild test -workspace AudiobookForge.xcworkspace -scheme AudiobookForge -destination 'platform=macOS' -quiet
  ```
- **Run targeted tests**:
  ```bash
  xcodebuild test -workspace AudiobookForge.xcworkspace -scheme AudiobookForge -destination 'platform=macOS' -only-testing:AudiobookForgeTests/<TestSuiteName> -quiet
  ```
- **Rebuild localization catalog (`Localizable.xcstrings`)** after adding or editing any `L("...")` / `String(localized:)` strings:
  ```bash
  python3 scripts/l10n_build_catalog.py
  ```
- **Build & package release**: see `scripts/build_app.sh`. Release binaries must be stripped of debug symbols (verify `0` local user path hits in the binary) and ad-hoc signed (`codesign --verify --deep --strict`).

## Code Comment Policy

- Comments must explain **what the code does**, **why a design decision or invariant exists**, or **what non-obvious edge case / hardware constraint it handles**.
- **Never** reference work-package IDs (e.g. `WP1`, `WP 4.2`), implementation plan numbers/names (e.g. `plan-8.4`, `Feinschliff-Plan`), audit rounds, or unrelated projects inside source code comments, docstrings, or test names.

## Architecture Invariants

- **Settings mirror test:** Every persisted field in `AppSettings` must be listed in exactly one bucket in `SettingsView.settingsBuckets` (`AudiobookForge/Sources/UI/Settings/SettingsView.swift`). Adding a setting without updating `settingsBuckets` fails `SettingsMirrorTests`.
- **Localization:** Every user-facing string (including `RunProgress` details, `RunLogger` lines shown in the mini-terminal, and chapter/section labels) must go through `L("...")` or `String(localized:)` and have translations in `scripts/l10n_*.json` + rebuilt `Localizable.xcstrings`.
- **Memory hygiene:** Keep MLX Metal caches bounded (`ABF_MLX_CACHE_MB` + batched `mx.clear_cache()` every 20 segments and on exit) and explicitly unload resident in-process CoreML/Neural Engine runtimes (`SupertonicCoreMLRuntime`, `PhononNeuralEngine`) between books and phases.
- **No external network downloads during tests:** Unit tests must run fully offline and use isolated temporary directories (never mutate real user files under `~/Library/Application Support/AudiobookForge`).

## Git & Workspace Rules

- Author/committer identity for releases: `pyMoLt`, with **no** AI attribution or `Co-authored-by` lines.
- Do not commit temporary build folders, `DerivedData/`, `releases/`, snapshot images, or local agent state files (`PROGRESS.md`, `PROGRESS-LOG.md`).
- Project planning documents live outside the git repo in `../dev-docs/umsetzungsplaene/`.
