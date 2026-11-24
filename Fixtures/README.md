# Fixtures

Inputs that the tests read, and the output expected for them. Tests locate this directory through `Fixtures` in `Tests/TestSupport`.

## Rules

- A fixture is either synthetic, written for this repository, or taken from an open-source project whose license allows redistribution under MIT terms. A fixture taken from another project keeps that project's license file next to it and is listed below with its source.
- Nothing from a private codebase goes in here: no names, paths, numbers, logs or files.
- Keep fixtures small. A fixture shows one situation, with only the files that situation needs.
- Fixtures are never built. Swift files in them only need to exist and have the right number of lines.

## Layout

| Path | Contents |
| --- | --- |
| `projects/<name>/` | A repository as the tool would be pointed at it: project specs, Xcode projects, package manifests and sources. |
| `expected/<name>/` | What the tool prints for a fixture: `<scheme>.<output>`, or `<scheme>.<project>.<output>` when the project is named with `--project`. |

A directory is added here when the first fixture of its kind is added. Recorded build logs will go in `logs/`.

## Projects

| Fixture | Source | What it shows |
| --- | --- | --- |
| `projects/sample-app` | Synthetic | An app in the usual modular shape, described twice: by an XcodeGen spec with an include and a target template, and by `Sample.xcodeproj`, the project XcodeGen writes for that spec. Two apps share a source file; a scheme lists a test target for testing only. `Packages/` holds two local packages, one of which computes its targets in the manifest and has dependencies limited to a platform. `SourcePackages/checkouts/` holds three remote packages with a binary target, a custom path, `sources` and `exclude`; one of them is used on macOS only. `Package.resolved` also pins a package that nothing uses. |
| `projects/synchronized-folders` | Synthetic | A hand-written Xcode 16 project whose targets get their sources from folders kept in sync with the file system. One target leaves files out of its folder, another target takes a single file from a folder it does not own, and a local package sits inside a synchronized folder. |
| `projects/spec-repeated-keys` | Synthetic | An XcodeGen spec that repeats keys inside one mapping. The last value of each must win. |
| `projects/spec-brace-globs` | Synthetic | An XcodeGen spec whose source includes and excludes use `{a,b}` alternatives. |
| `projects/nested-checkout-package` | Synthetic | A remote package whose manifest declares path dependencies inside its own checkout: one linked by the library, and one used only by its tests. Both must keep the checkout's remote origin. |

All package names and URLs in the fixtures are invented.

## Changing fixtures

- `sample-app/Sample.xcodeproj` is generated. After changing `sample-app/project.yml` or its sources, rewrite it with `SWIFT_DOCTOR_REGENERATE_FIXTURES=1 swift test --filter FixtureGeneration`.
- After any change that alters the tool's output for a fixture, rewrite `expected/` with `SWIFT_DOCTOR_REGENERATE_FIXTURES=1 swift test --filter GoldenOutputTests`, and read the diff before committing it.
- The list of cases is in `Tests/DoctorCoreTests/GoldenOutputTests.swift` and, for the command line, in `Scripts/smoke-test.sh`. Keep the two in step.
