<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/arjunrawal1/swift-doctor/main/assets/swift-doctor-logo-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/arjunrawal1/swift-doctor/main/assets/swift-doctor-logo-light.svg">
  <img alt="swift-doctor" src="https://raw.githubusercontent.com/arjunrawal1/swift-doctor/main/assets/swift-doctor-logo-light.svg" width="210">
</picture>

[![npm version](https://img.shields.io/npm/v/swift-doctor?style=flat&colorA=111827&colorB=0f766e)](https://www.npmjs.com/package/swift-doctor)
[![GitHub release](https://img.shields.io/github/v/release/arjunrawal1/swift-doctor?style=flat&colorA=111827&colorB=0f766e)](https://github.com/arjunrawal1/swift-doctor/releases)
[![CI](https://img.shields.io/github/actions/workflow/status/arjunrawal1/swift-doctor/ci.yml?branch=main&style=flat&label=CI&colorA=111827)](https://github.com/arjunrawal1/swift-doctor/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-0f766e?style=flat&colorA=111827)](LICENSE)
[![Docs](https://img.shields.io/badge/docs-54%20rules-0f766e?style=flat&colorA=111827)](https://arjunrawal1.github.io/swift-doctor/)

**Your agent writes bad Swift. This catches it.**

Offline, zero-build codebase health CLI for Swift, SwiftUI, and Xcode. Scans XcodeGen specs, `.xcodeproj` projects, and standalone `Package.swift` packages in under a second to produce a **0–100 health score** and ranked, actionable fixes across **six pillars (`54` rules)** — free (**$0 USD, MIT license**), with zero builds required, zero telemetry, and native macOS & Linux binaries.

[Documentation →](https://arjunrawal1.github.io/swift-doctor/) · [Browse all 54 rules →](https://arjunrawal1.github.io/swift-doctor/rules/index.html) · [Compare vs SwiftLint & Periphery →](https://arjunrawal1.github.io/swift-doctor/compare.html) · [Guides →](https://arjunrawal1.github.io/swift-doctor/guides/slow-xcode-builds.html) · [FAQ →](https://arjunrawal1.github.io/swift-doctor/faq.html) · [Corpus →](https://arjunrawal1.github.io/swift-doctor/corpus.html) · [`llms.txt`](https://arjunrawal1.github.io/swift-doctor/llms.txt) · [`llms-full.txt`](https://arjunrawal1.github.io/swift-doctor/llms-full.txt)

---

## Quick Start

### 1. Run a scan

Run directly from any SwiftPM package, `.xcodeproj`, or XcodeGen repository root:

```bash
# Prebuilt native binary via npx (macOS universal & Linux x86_64/arm64, zero JS dependencies)
npx -y swift-doctor@latest

# Or install via Homebrew
brew install arjunrawal1/tap/swift-doctor
swift-doctor
```

![swift-doctor terminal demo](https://raw.githubusercontent.com/arjunrawal1/swift-doctor/main/assets/swift-doctor-demo.png)

### 2. Install for AI coding agents

Install the self-contained skill for Cursor, Claude Code, Codex, and OpenCode (`.agents/skills/`) with zero network calls:

```bash
npx -y swift-doctor@latest install --yes

# Optional: wire agent hooks (.cursor/hooks.json, .claude/settings.json), staged git pre-commit hook, and CI
swift-doctor install --yes --agent-hooks --staged-hook --ci

# Or install via Skills CLI
npx skills add arjunrawal1/swift-doctor
```

### 3. Run in CI

Generate `.github/workflows/swift-doctor.yml` with advisory defaults, sticky PR score summaries, inline review comments on changed Swift lines, and a commit status check:

```bash
npx -y swift-doctor@latest ci install
```

Or add the composite GitHub Action directly (`@v0` or `@v1`):

```yaml
- uses: actions/checkout@v4
  with:
    fetch-depth: 0
- uses: arjunrawal1/swift-doctor@v1
  with:
    blocking: none
    scope: lines
    comment: true
    comment-on-clean: true
    review-comments: true
    commit-status: true
```

---

## Open-Source Corpus Scores

Verified on five pinned open-source Swift repositories (Linux `x86_64` static musl binary, warm cache):

| Repository | Pinned Commit | Layout | Swift Files | Warm | Score | Build | Perf | Corr | Arch | Sec | A11y |
| --- | --- | --- | ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `apple/swift-argument-parser` | `56a2bc5f` | Pure `Package.swift` | 96 | 0.04s | **98 Good** | 100 | 100 | 92 | 96 | 100 | n/a |
| `Alamofire/Alamofire` | `e2b7fd32` | `.xcodeproj` + SPM | 44 | 0.06s | **96 Good** | 100 | 100 | 83 | 100 | 97 | n/a |
| `kickstarter/ios-oss` | `b6538795` | `.xcodeproj` + 7 SPM | 3,044 | 0.34s | **89 Fair** | 92 | 88 | 81 | 88 | 100 | 90 |
| `wikimedia/wikipedia-ios` | `102c87c0` | `.xcodeproj` + 4 SPM | 1,376 | 0.53s | **87 Fair** | 100 | 82 | 72 | 90 | 90 | 87 |
| `Dimillian/IceCubesApp` | `98098b9c` | `.xcodeproj` + 13 SPM | 1,498 | 0.13s | **85 Fair** | 97 | 83 | 72 | 91 | 91 | 73 |

Pure SwiftPM libraries without SwiftUI or UIKit targets automatically mark `Accessibility` as `n/a` and re-normalize weights across the other five pillars.

## Six Pillars (54 Starter Rules)

| Pillar | Weight | Rules | Focus |
| --- | ---: | ---: | --- |
| [**Build**](https://arjunrawal1.github.io/swift-doctor/rules/index.html) (`build/*`) | 20% | 11 | Third-party source builds with prebuilt binaries, always-run scripts, Debug settings, duplicate compilation, macro toolchain, generated code, oversized modules, rebuild fan-out, dependency chains, slow type-checks (`--build-log`), serial pre-compile overhead |
| [**Performance**](https://arjunrawal1.github.io/swift-doctor/rules/index.html) (`performance/*`) | 20% | 12 | Eager `ScrollView` stacks, non-constant lazy `ForEach`, `AnyView`, render-path allocations, `GeometryReader` overuse, main-thread sync I/O, legacy image contexts, app-only dynamic frameworks, loose unthinned images, Release size/ObjC `+load`, inefficient collection chains, `await` waterfalls |
| [**Correctness**](https://arjunrawal1.github.io/swift-doctor/rules/index.html) (`correctness/*`) | 20% | 11 | `@ObservedObject` inline init, unstable `ForEach` IDs, state mutation in `body`, unmanaged `.onAppear` tasks, cooperative thread blocking, unguarded `@unchecked Sendable`, actor reentrancy stale checks, unmanaged observers/timers, escaping `self` cycles, `Task.detached`, production force unwraps |
| [**Architecture**](https://arjunrawal1.github.io/swift-doctor/rules/index.html) (`architecture/*`) | 15% | 6 | Unused target/package dependencies, orphaned Swift files, `@_exported import`, giant views/functions, unisolated global mutable state, deprecated Apple APIs |
| [**Security**](https://arjunrawal1.github.io/swift-doctor/rules/index.html) (`security/*`) | 15% | 8 | Hardcoded secrets/keys, sensitive `UserDefaults`/`@AppStorage`, weak Keychain accessibility, ATS arbitrary loads/weak TLS, broken crypto, SQL string interpolation, unsafe `WKWebView`/TLS bypasses, missing `PrivacyInfo.xcprivacy` required-reason declarations |
| [**Accessibility**](https://arjunrawal1.github.io/swift-doctor/rules/index.html) (`accessibility/*`) | 10% | 6 | Icon-only `Button` labels, unlabelled `Image`s, `.onTapGesture` instead of `Button`, fixed font sizes breaking Dynamic Type, `.accessibilityHidden(true)` on interactive controls, unreduced repeating animations |

Formatting, whitespace, and naming nitpicks are intentionally excluded.

## CLI Commands

```bash
# Full scan (default shows top 3 findings; --verbose shows all)
swift-doctor [path] [--scheme App] [--verbose]

# Deterministic camelCase JSON or numeric score only
swift-doctor [path] --json [--json-out report.json] [--json-compact]
swift-doctor [path] --score

# Diff-scoped & staged scans (file-level AST rules)
swift-doctor --scope lines --base origin/main
swift-doctor --staged --blocking error

# Calibrate Build findings with an xcodebuild text log (or capture on macOS)
swift-doctor [path] --scheme App --build-log ci.log
swift-doctor measure [path] --scheme App [--print]

# Inspect any finding with a highlighted source code frame & fix steps
swift-doctor why 1
swift-doctor why Sources/App/FeedView.swift:42

# Browse, explain, or configure rules in doctor.config.json
swift-doctor rules list [--category Security] [--tag swiftui] [--no-color]
swift-doctor rules explain correctness/actor-reentrancy-stale-check
swift-doctor rules set architecture/giant-view-or-function off

# Manage GitHub Actions CI workflow
swift-doctor ci install
swift-doctor ci config --blocking error --scope lines
swift-doctor ci upgrade

# Introspect the resolved project/package module graph
swift-doctor model [path] --scheme App --list modules [--json]
```

### Exit Codes

| Code | Meaning |
| --- | --- |
| `0` | Clean run (or only non-blocking findings under `--blocking`) |
| `1` | Blocking findings reached `ciFailure`, invalid input/config, or runtime error |
| `2` | `xcodebuild` build failure during `swift-doctor measure` (or project loading error in `swift-doctor model`) |
| `<code>` | Warnings remain without blocking errors when `--warning-exit-code <code>` is set |

## Configuration & Inline Disables

`swift-doctor` walks up from the scanned directory to discover `doctor.config.json` or `doctor.config.jsonc` (comments and trailing commas supported; see [`Schemas/doctor.config.schema.json`](Schemas/doctor.config.schema.json) and [`Schemas/report.schema.json`](Schemas/report.schema.json)):

```jsonc
{
  "$schema": "https://arjunrawal1.github.io/swift-doctor/schemas/doctor.config.schema.json",
  "schemes": ["App"],
  "blocking": "error",
  "rules": {
    "correctness/force-unwrap-production": "warn"
  },
  "ignore": {
    "files": ["Generated/**"],
    "findings": [
      { "id": "build/always-run-script::swiftgen", "reason": "Migrating to build plugin", "expires": "2027-03-01" }
    ]
  }
}
```

For individual `file-level` Swift findings, use `// swift-doctor-disable-next-line <rule-id> -- <reason>` or block directives `// swift-doctor-disable` / `// swift-doctor-enable`. Inline-suppressed findings stay in the 0–100 score (`acceptedPoints`); pass `--no-respect-inline-disables` for audit runs.

## Offline & Privacy Guarantee

- **100% offline by default:** never compiles your project, never uploads source code, and sends zero telemetry or crash reports.
- **Explicit opt-in network flags:** `--fetch` downloads pinned SwiftPM checkouts from `Package.resolved`, and `--online` checks GitHub Releases for prebuilt XCFrameworks. Neither runs unless passed explicitly.
- **Multi-scheme Xcode repos:** pass `--scheme App` (or `--scheme App,Widget`) in scripts/CI, or `-y` to analyze all schemes automatically.

## Building & Testing from Source

Requires Swift 6.0+ (Xcode 16+ on macOS or a [swift.org toolchain](https://www.swift.org/install/) on Linux):

```bash
swift build --product swift-doctor
swift test
bin="$(swift build --show-bin-path)/swift-doctor"
Scripts/smoke-test.sh "$bin"
Scripts/npm-smoke-test.sh "$bin"
Scripts/hygiene-check.sh
Scripts/vendor.sh --check
Scripts/generate-docs.sh "$bin"
```

Release binaries (`Scripts/build-release.sh`): `macos-universal` (`arm64` + `x86_64`), `linux-x86_64` (static musl), and `linux-aarch64` (static musl).

## Contributing & License

Contributions welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) and [CHANGELOG.md](CHANGELOG.md).

MIT. See [LICENSE](LICENSE) and [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt). Vendored dependencies under `Vendor/` retain their respective licenses.
