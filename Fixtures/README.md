# Fixtures

Inputs that the tests read. Tests locate this directory through `Fixtures` in `Tests/TestSupport`.

## Rules

- A fixture is either synthetic, written for this repository, or taken from an open-source project whose license allows redistribution under MIT terms. A fixture taken from another project keeps that project's license file next to it and is listed below with its source.
- Nothing from a private codebase goes in here: no names, paths, numbers, logs or files.
- Keep fixtures small. A fixture shows one situation, with only the files that situation needs.
- Fixtures are never built. Swift files in them only need to exist and have the right number of lines.

## Layout

| Path | Contents |
| --- | --- |
| `projects/<name>/` | A repository as the tool would be pointed at it: project specs, Xcode projects, package manifests and sources. |

A directory is added here when the first fixture of its kind is added. Recorded build logs will go in `logs/`.

## Projects

| Fixture | Source | What it shows |
| --- | --- | --- |
| `projects/spec-repeated-keys` | Synthetic | An XcodeGen spec that repeats keys inside one mapping. The last value of each must win. |
| `projects/spec-brace-globs` | Synthetic | An XcodeGen spec whose source includes and excludes use `{a,b}` alternatives. |
