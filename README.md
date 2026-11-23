# swift-build-doctor

Finds what makes a Swift or Xcode build slow.

`swift-build-doctor` reads a repository's project files, package manifests and build settings, and reports a short, ranked list of build-time problems. Each finding gives an estimated cost for cold builds and for incremental builds, and a concrete fix. It needs no build to run. Given a build log, it reports measured costs in place of estimates. Output is a terminal report or JSON.

## Status

Pre-release. The package builds and the command runs, but it does not analyse anything yet. There is nothing to install.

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
| `Sources/DoctorCore` | The library behind the command. |
| `Tests` | Unit tests. `Tests/VendorTests` covers the patches described in `Vendor/README.md`. |
| `Fixtures` | Synthetic repositories that the tests read. See [Fixtures/README.md](Fixtures/README.md). |
| `Vendor` | Patched copies of three upstream packages. See [Vendor/README.md](Vendor/README.md). |
| `Scripts` | `vendor.sh` re-creates `Vendor`; `build-release.sh` builds release executables. |

## Continuous integration

Every pull request is built and tested on Linux, and the static Linux executable is built and run. The macOS job runs on pushes to `main` and on manual runs. To run it on a pull request, put `[macos]` in the message of the pull request's latest commit.

## License

MIT. See [LICENSE](LICENSE). The packages under `Vendor` keep their own licenses.
