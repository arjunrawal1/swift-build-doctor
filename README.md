# swift-doctor

A local, offline-by-default codebase health diagnostic CLI for Swift and Xcode projects.

`swift-doctor` inspects XcodeGen specs, `.xcodeproj` projects, standalone `Package.swift` packages, build settings, plists, assets, git history, and Swift source ASTs to produce a **0–100 health score** and ranked, actionable findings across **six pillars** (`54` starter rules) — with zero builds required, zero telemetry, and zero network calls unless you opt in with `--fetch` or `--online`.

## Quick Start

```bash
# Homebrew (macOS universal & Linux x86_64/arm64)
brew install arjunrawal1/tap/swift-doctor

# npx / npm (prebuilt native binaries, no install script)
npx swift-doctor@latest
```

Run from any SwiftPM package, `.xcodeproj`, or XcodeGen repository root:

```bash
swift-doctor
```

### Example Output (`apple/swift-argument-parser`)

```text
✔ Scanned 96 Swift files (18.7k lines, 10 modules) in 0.1s

Swift Doctor — swift-argument-parser (scheme "swift-argument-parser", Debug)
Score: 98 / 100 Good
  Build 100 (static) · Performance 100 · Correctness 92 · Architecture 96 · Security 100 · Accessibility n/a
  Top 3 fixes would bring the score to 100.

45 issues (42 scored, 3 not scored)
Build: 3 warnings
Correctness: 34 warnings
Architecture: 8 warnings
```

## Open-Source Corpus Scores

Verified on five pinned open-source Swift repositories (Linux `x86_64` static binary, warm cache):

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
| **Build** (`build/*`) | 20% | 11 | Third-party source builds with prebuilt binaries, always-run scripts, Debug settings, duplicate compilation, macro toolchain, generated code, oversized modules, rebuild fan-out, dependency chains, slow type-checks (`--build-log`), serial pre-compile overhead |
| **Performance** (`performance/*`) | 20% | 12 | Eager `ScrollView` stacks, non-constant lazy `ForEach`, `AnyView`, render-path allocations, `GeometryReader` overuse, main-thread sync I/O, legacy image contexts, app-only dynamic frameworks, loose unthinned images, Release size/ObjC `+load`, inefficient collection chains, `await` waterfalls |
| **Correctness** (`correctness/*`) | 20% | 11 | `@ObservedObject` inline init, unstable `ForEach` IDs, state mutation in `body`, unmanaged `.onAppear` tasks, cooperative thread blocking, unguarded `@unchecked Sendable`, actor reentrancy stale checks, unmanaged observers/timers, escaping `self` cycles, `Task.detached`, production force unwraps |
| **Architecture** (`architecture/*`) | 15% | 6 | Unused target/package dependencies, orphaned Swift files, `@_exported import`, giant views/functions, unisolated global mutable state, deprecated Apple APIs |
| **Security** (`security/*`) | 15% | 8 | Hardcoded secrets/keys, sensitive `UserDefaults`/`@AppStorage`, weak Keychain accessibility, ATS arbitrary loads/weak TLS, broken crypto, SQL string interpolation, unsafe `WKWebView`/TLS bypasses, missing `PrivacyInfo.xcprivacy` required-reason declarations |
| **Accessibility** (`accessibility/*`) | 10% | 6 | Icon-only `Button` labels, unlabelled `Image`s, `.onTapGesture` instead of `Button`, fixed font sizes breaking Dynamic Type, `.accessibilityHidden(true)` on interactive controls, unreduced repeating animations |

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
swift-doctor why Sources/App/FeedView.swift:42
swift-doctor why 1

# Browse, explain, or configure rules in doctor.config.json
swift-doctor rules list [--category Security] [--tag swiftui] [--no-color]
swift-doctor rules explain correctness/actor-reentrancy-stale-check
swift-doctor rules set architecture/giant-view-or-function off

# Set up coding-agent skills, hooks, and GitHub Actions CI
swift-doctor install --yes [--agent-hooks] [--staged-hook] [--ci]
swift-doctor ci install
swift-doctor ci config --blocking error --scope lines
swift-doctor ci upgrade

# Introspect the resolved project/package module graph
swift-doctor model [path] --scheme App --list modules
```

### Exit Codes

| Code | Meaning |
| --- | --- |
| `0` | Clean run (or only non-blocking findings under `--blocking`) |
| `1` | Blocking findings reached `ciFailure`, invalid input/config, or runtime error |
| `<code>` | Warnings remain without blocking errors when `--warning-exit-code <code>` is set |

## Configuration & Inline Disables

`swift-doctor` walks up from the scanned directory to discover `doctor.config.json` or `doctor.config.jsonc` (comments and trailing commas supported; see `Schemas/doctor.config.schema.json` and `Schemas/report.schema.json`):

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

## GitHub Actions CI

Run `swift-doctor ci install` (or add `.github/workflows/swift-doctor.yml` directly):

```yaml
- uses: arjunrawal1/swift-doctor@v1
  with:
    blocking: none
    scope: lines
    comment: true
    review-comments: true
    commit-status: true
```

## Building & Testing from Source

Requires Swift 6.0+ (Xcode 16+ on macOS or a [swift.org toolchain](https://www.swift.org/install/) on Linux):

```bash
swift build
swift test
Scripts/smoke-test.sh "$(swift build --show-bin-path)/swift-doctor"
Scripts/vendor.sh --check
Scripts/generate-docs.sh
```

Release binaries (`Scripts/build-release.sh`): `macos-universal` (`arm64` + `x86_64`), `linux-x86_64` (static musl), and `linux-aarch64` (static musl).

## License

MIT. See [LICENSE](LICENSE). Vendored dependencies under `Vendor/` retain their respective licenses.
