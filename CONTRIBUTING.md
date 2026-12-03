# Contributing to `swift-doctor`

Thanks for helping improve `swift-doctor`!

## Prerequisites

- **Swift 6.0+** (Xcode 16+ on macOS, or a [swift.org](https://www.swift.org/install/) toolchain on Linux)
- **Node.js 18+** (only needed for `Scripts/npm-smoke-test.sh` and testing `.github/actions/swift-doctor/run.mjs`)

## Local Development & Verification

```bash
# Build and run the full Swift Testing suite
swift build --product swift-doctor
swift test

# Run CLI fixture & end-to-end smoke tests
bin="$(swift build --show-bin-path)/swift-doctor"
Scripts/smoke-test.sh "$bin"
Scripts/npm-smoke-test.sh "$bin"

# Verify hygiene, self-scan, vendored patches, and generated docs
Scripts/hygiene-check.sh
"$bin" --blocking error --no-color
Scripts/vendor.sh --check
Scripts/generate-docs.sh "$bin"
```

## Design Principles

- **Offline-by-default & zero telemetry:** Never add network calls or analytics unless explicitly gated behind `--fetch` or `--online`.
- **High-signal rules only:** Formatting, whitespace, and naming nitpicks are intentionally excluded. Every rule should carry high precision and an actionable fix.
- **Deterministic output:** JSON output uses `schemaVersion: 1`, `camelCase` keys, and stable sorting validated against `Schemas/report.schema.json`.
- **Synthetic or OSS-licensed fixtures only:** Never include private or proprietary code, paths, or logs in `Fixtures/` or tests.

## Adding or Refining a Rule

1. Implement the rule under `Sources/DoctorCore/Rules/<Pillar>/` and register it in `Sources/DoctorCore/Engine/RuleRegistry.swift`.
2. Add both positive and negative (false-positive guard) unit tests under `Tests/DoctorCoreTests/`.
3. Regenerate the static docs site (`Scripts/generate-docs.sh`) so the rule's HTML page and `docs/llms.txt` stay in sync.
4. Keep `skills/swift-doctor/SKILL.md` in parity with `Sources/DoctorCore/Adoption/AgentSkillContent.swift`.
