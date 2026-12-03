# Changelog

All notable changes to `swift-doctor` are documented in this file.

## [0.2.0] - 2026-12-03

### Added
- TTY color score card with doctor status badge, shaded 30-character progress bar (`█`/`▓`/`░`), and top-fix projected score gain (`+N`).
- Repo-root `skills/swift-doctor/SKILL.md` (`npx skills add arjunrawal1/swift-doctor`) and `.cursor-plugin/plugin.json`.
- Codex / OpenCode `.agents/skills/swift-doctor/SKILL.md` support in `swift-doctor install`.
- Proper hook registration in `.cursor/hooks.json` (`afterFileEdit`) and `.claude/settings.json` (`PostToolUse`) when running `swift-doctor install --agent-hooks`.
- `--json` flag alias on `swift-doctor model`.
- GitHub Action (`action.yml`) SHA-256 verification against `SHA256SUMS.txt`, binary & lint `actions/cache`, shallow-clone PR base commit fetch fallback, and `comment-on-clean` input.
- `THIRD_PARTY_LICENSES.txt` bundled into all release archives, npm binary packages, and Homebrew formula installs.
- Repo-root `doctor.config.json` for CI self-dogfooding, `Scripts/hygiene-check.sh`, `CHANGELOG.md`, `CONTRIBUTING.md`, and issue templates.
- Floating `v1` GitHub Action tag automatically updated on stable releases; automatic GitHub Pages deploys on pushes to `main`.

### Fixed
- Fixed all 54 rule `docs` URLs (`RuleMetadata.docsBaseURL`) to point to live `/rules/<id>.html` pages instead of 404 `/docs/rules/<id>`.
- Fixed `$schema` and `$id` URLs in `DoctorConfigEditor` and `Schemas/*.json` from `/schema/` (404) to `/schemas/` (200).
- Fixed false positive in `security/unsafe-webview-or-tls` on bare `"javascript:"` scheme literals in sanitizer/prefix checks (while still catching `"javascript:<payload>"` and `"javascript:" + payload`).
- Wired `config.base` from `doctor.config.json` into diff-scoped `AnalyzeCommand` scans.
- Shortened `Next:` CLI hint to `swift-doctor why <file:line>` for file-level findings.
- Shipped `README.md` and `LICENSE` inside the `swift-doctor` npm package so npmjs.com renders full documentation, and fixed `npm pkg fix` manifest metadata (`git+https://` repository URL, `directory`, `bugs`).

## [0.1.1] - 2026-12-03

### Fixed
- Hardened `swift-doctor measure` exit code checks, `build/slow-type-check` deduplication, compile-density calibration, and release semver embedding.

## [0.1.0] - 2026-12-03

### Added
- Initial release with 6-pillar health engine, 54 starter rules, local 0–100 scorer, SwiftSyntax AST engine, `xcodebuild` log calibration & `measure` command, `why` code frames, `install`/`ci` commands, composite GitHub Action, static docs site, Homebrew formula, and npm wrapper packages.
