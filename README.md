# swift-build-doctor

Finds what makes a Swift or Xcode build slow.

`swift-build-doctor` reads a repository's project files, package manifests and build settings, and reports a short, ranked list of build-time problems. Each finding gives an estimated cost for cold builds and for incremental builds, and a concrete fix. It needs no build to run. Given a build log, it reports measured costs in place of estimates. Output is a terminal report or JSON.

## Status

Pre-release. The tool reads a project and reports what a scheme compiles. The rules that turn that into findings are not written yet, and there is nothing to install.

## What it does today

Run it in a repository and name a scheme:

```
$ swift-build-doctor --scheme Sample
swift-build-doctor · Sample · scheme "Sample" · Debug

Read      project.yml and 1 include, 2 local packages, 3 remote packages
Compiles  18 Swift files, 608 lines, 12 modules, plus 2 C-family files; 56% of lines are third-party
```

It reads:

- **The project**: an XcodeGen spec or an `.xcodeproj`, including folders that Xcode keeps in sync with the file system. With several candidates in the repository, choose one with `--project`.
- **Swift packages**: local packages, and remote packages whose sources are on disk. Manifests are evaluated with `swift package dump-package`, so targets that a manifest computes are found. Without a Swift toolchain it falls back to reading manifests as text and says that the result is approximate.
- **`Package.resolved`**, for the pinned versions.

From these it works out which modules the scheme builds, following target and package dependencies and their platform conditions, and which files each module compiles.

| Command | Prints |
| --- | --- |
| `swift-build-doctor [path] --scheme <name>` | The summary above. |
| `swift-build-doctor model [path] --scheme <name>` | One line per module: origin, kind, Swift files, Swift lines, C-family files. |
| `... model --list files` | Every compiled file with the module that compiles it. |
| `... model --list packages` | One line per package, with its pinned version. |
| `... model --list schemes` | The schemes and the targets each builds. |
| `... model --list unresolved` | Dependencies that could not be matched to a module. |

Add `--format json` to either command for JSON. Errors exit with code 2; with `--format json` they are also reported as a JSON document with `"ok": false`.

### Remote packages

The sources of remote packages are looked for in `SourcePackages/checkouts` and `.build/checkouts` inside the repository, or wherever `--checkouts <dir>` points. That is the directory `xcodebuild -clonedSourcePackagesDirPath` fills, and it is in Xcode's DerivedData folder otherwise.

`--fetch` downloads every package pinned in `Package.resolved` at its pinned revision into the tool's cache, and later runs reuse those copies. Nothing is downloaded without `--fetch`. A package that is needed but not on disk is named in the output and left out of the counts.

### What is not read yet

- `.xcworkspace` files and projects that refer to other projects.
- A repository that is only a Swift package, with no Xcode project.
- Package checkouts in DerivedData; name the directory with `--checkouts`.
- Files that are generated during the build, such as asset symbols and resource accessors. A build log lists a few more compiled files than this tool for that reason.

Manifests are evaluated by the Swift toolchain on the machine. A manifest that behaves differently on Linux and macOS, or has a variant for another Swift version, is read as this toolchain sees it.

### Cache

Evaluated manifests and fetched packages are kept in `~/Library/Caches/swift-build-doctor` on macOS and in `$XDG_CACHE_HOME/swift-build-doctor` or `~/.cache/swift-build-doctor` on Linux. Set `SWIFT_BUILD_DOCTOR_CACHE` to use another directory. Evaluating a manifest writes nothing into the package.

## Building

You need Swift 6.0 or later: Xcode 16 or later on macOS, or a [swift.org toolchain](https://www.swift.org/install/) on Linux.

```bash
swift build
swift test
swift run swift-build-doctor --help
```

Release executables are built by `Scripts/build-release.sh` and written to `dist/`:

| Command | Result |
| --- | --- |
| `Scripts/build-release.sh macos-universal` | One macOS executable for arm64 and x86_64. |
| `Scripts/build-release.sh linux-x86_64` | A statically linked Linux executable. |
| `Scripts/build-release.sh linux-aarch64` | The same for arm64, cross-compiled. |

The Linux builds link against musl and need the [Swift static Linux SDK](https://www.swift.org/documentation/articles/static-linux-getting-started.html) that matches your toolchain. The resulting executable depends on no shared library.

## Layout

| Path | Contents |
| --- | --- |
| `Sources/CLI` | The `swift-build-doctor` command. |
| `Sources/DoctorCore` | The library behind the command: loaders in `Loading`, the model in `Model` and `Graph`, output in `Report`. |
| `Tests` | Unit tests. `Tests/VendorTests` covers the patches described in `Vendor/README.md`. |
| `Fixtures` | Synthetic repositories that the tests read, and the output expected for them. See [Fixtures/README.md](Fixtures/README.md). |
| `Vendor` | Patched copies of three upstream packages. See [Vendor/README.md](Vendor/README.md). |
| `Scripts` | `vendor.sh` re-creates `Vendor`; `build-release.sh` builds release executables; `smoke-test.sh` checks an executable against `Fixtures/expected`. |

## Testing

`swift test` runs the unit tests. They evaluate the fixtures' package manifests, so they need the `swift` command.

The output for each fixture is compared with the files in `Fixtures/expected`, twice: by the unit tests through the library, and by `Scripts/smoke-test.sh <executable>` through the command line. The second is how the statically linked Linux executable is tested, because the unit tests cannot run against musl. After an intended change to the output, rewrite the expected files with:

```bash
SBD_REGENERATE_FIXTURES=1 swift test --filter GoldenOutputTests
```

## Continuous integration

Every pull request is built and tested on Linux, and the static Linux executable is built and checked against the fixtures. The macOS job runs on pushes to `main` and on manual runs. To run it on a pull request, put `[macos]` in the message of the pull request's latest commit.

## License

MIT. See [LICENSE](LICENSE). The packages under `Vendor` keep their own licenses.
