# swift-doctor

A local, offline-by-default health diagnostic CLI for Swift and Xcode codebases.

`swift-doctor` reads a repository's project files, package manifests, build settings, CI workflows, git history, and source code, and reports a ranked set of codebase health findings with a unified 0-to-100 score and concrete fixes. Nothing is built, no telemetry is collected, and no network calls are made unless `--fetch` or `--online` is explicitly passed.

## Status

Milestone M3 is in place:
- **6-pillar rule engine** (`Build`, `Performance`, `Correctness`, `Architecture`, `Security`, `Accessibility`) with domain tags, capability gating, and `skippedChecks` reporting.
- **Unified local 0–100 scorer** with `static`, `log`, and `measured` Build score bases, active-pillar weight normalization, top-3 fix score projection, and anti-gaming accounting (`acceptedPoints`).
- **11 `build/*` rules**: 9 static rules (`build/third-party-source`, `build/always-run-script`, `build/debug-settings`, `build/duplicate-compilation`, `build/macro-toolchain`, `build/generated-code`, `build/oversized-module`, `build/rebuild-fanout`, `build/dependency-chain`) plus 2 log/measured rules (`build/slow-type-check`, `build/fixed-overhead`).
- **`xcodebuild` text-log parser & `measure` command**: parses Build Timing Summary, wall-clock phases, `-warn-long-function-bodies` / `-warn-long-expression-type-checking` warnings (with `\ ` path unescaping), and always-run script notes from `--build-log <file>` (`--log <file>`) / `--incremental-log <file>`, or runs clean + one-file-edit `xcodebuild` builds directly on macOS via `swift-doctor measure`.
- **`doctor.config.json` / `.jsonc` configuration** with JSON Schemas (`Schemas/doctor.config.schema.json` and `Schemas/report.schema.json`).
- **Terminal & camelCase JSON reports**, `measure`, `rules` management subcommands, `why <id>` inspection, and `model` introspection.

## Usage

```bash
# Scan the current repository (shows score, pillar breakdown, and top 3 findings)
swift-doctor --scheme App

# Calibrate static build findings and run log rules using a captured xcodebuild CI log
swift-doctor ./MyApp --scheme App --build-log ci-build.log --json

# Combine cold + incremental logs (or --incremental-seconds) for a measured Build score
swift-doctor ./MyApp --scheme App --build-log cold.log --incremental-log inc.log --basis measured

# Run clean + one-file-edit xcodebuild builds directly on macOS (or --print on any OS)
swift-doctor measure ./MyApp --scheme App
swift-doctor measure ./MyApp --scheme App --print

# Show every finding, fix steps, and finding IDs
swift-doctor ./MyApp --scheme App --verbose

# Emit deterministic camelCase JSON (or write to file)
swift-doctor ./MyApp --scheme App --json
swift-doctor ./MyApp --scheme App --json-out report.json --json-compact

# Print only the 0-100 headline score
swift-doctor ./MyApp --scheme App --score

# Inspect or configure rules
swift-doctor rules list --category Build --no-color
swift-doctor rules explain build/slow-type-check
swift-doctor rules set build/oversized-module off
swift-doctor why 1 ./MyApp --scheme App

# Inspect the resolved build graph directly
swift-doctor model ./MyApp --scheme App --list modules
```

### Exit codes

| Code | Meaning |
| --- | --- |
| `0` | Clean run (or only non-blocking findings) |
| `1` | Blocking findings (per `--blocking error\|warning\|none`), invalid arguments/config, or analysis error |
| `<code>` | Warnings present without blocking errors when `--warning-exit-code <code>` is set |

### Configuration (`doctor.config.json` / `.jsonc`)

`swift-doctor` walks up from the scanned directory to discover `doctor.config.json` or `doctor.config.jsonc` (comments and trailing commas supported). See `Schemas/doctor.config.schema.json` for all fields, including:
- `schemes`, `configuration`, `blocking`, `warnings`, `verbose`
- `categories` (`Build`, `Performance`, `Correctness`, `Architecture`, `Security`, `Accessibility`) and per-rule `rules` (`off` | `warn` | `error`)
- `ignore` (`rules`, `files`, `targets`, `tags`, `overrides`, and time-bounded `findings` with `expires`)
- `surfaces` (`cli`, `prComment`, `ciFailure`) and `thresholds`

### Remote packages & cache

Remote package sources are looked up in `SourcePackages/checkouts` and `.build/checkouts`, or wherever `--checkouts <dir>` points. Pass `--fetch` to download pinned packages from `Package.resolved` into the local cache (`~/Library/Caches/swift-doctor` on macOS, `$XDG_CACHE_HOME/swift-doctor` or `~/.cache/swift-doctor` on Linux; override with `SWIFT_DOCTOR_CACHE`). Pass `--online` to enable optional GitHub Releases prebuilt XCFramework lookups.

## Building & Testing

Requires Swift 6.0 or later (Xcode 16+ on macOS or a [swift.org toolchain](https://www.swift.org/install/) on Linux).

```bash
swift build
swift test
Scripts/smoke-test.sh "$(swift build --show-bin-path)/swift-doctor"
```

Release executables are built by `Scripts/build-release.sh` and written to `dist/`:

| Command | Result |
| --- | --- |
| `Scripts/build-release.sh macos-universal` | Universal macOS executable (`arm64` + `x86_64`). |
| `Scripts/build-release.sh linux-x86_64` | Statically linked Linux executable (musl). |
| `Scripts/build-release.sh linux-aarch64` | Statically linked Linux `arm64` executable (musl). |

## Layout

| Path | Contents |
| --- | --- |
| `Sources/CLI` | `swift-doctor` CLI (`analyze`, `measure`, `rules`, `why`, `model`, `version`). |
| `Sources/DoctorCore` | Project/package loaders (`Loading`), `xcodebuild` log parser (`Log`), model & graph (`Model`, `Graph`), rule engine (`Engine`), rules (`Rules`), scorer (`Scoring`), config (`Config`), and reports (`Report`). |
| `Schemas` | Draft 2020-12 JSON Schemas for `doctor.config.json` and `--json` reports. |
| `Tests` | Unit, scoring, config, golden, CLI integration, and vendor patch tests. |
| `Fixtures` | Synthetic repositories and golden expectations. |
| `Vendor` | Patched copies of upstream packages (verified by `Scripts/vendor.sh --check`). |
| `Scripts` | `vendor.sh`, `build-release.sh`, `smoke-test.sh`. |

## License

MIT. See [LICENSE](LICENSE). The packages under `Vendor` keep their own licenses.
