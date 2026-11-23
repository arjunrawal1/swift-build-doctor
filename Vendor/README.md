# Vendored packages

Three upstream packages are copied into this directory instead of being fetched by SwiftPM. `Scripts/vendor.sh` re-creates the directory from the upstream tags and the patches in `Vendor/patches`, and `Scripts/vendor.sh --check` verifies that nothing else has changed. CI runs the check.

Do not edit the copies by hand without also updating the patch that carries the change.

## What is vendored

| Package | Upstream | Version | Commit | License | Changed here |
| --- | --- | --- | --- | --- | --- |
| XcodeGen | [yonaskolb/XcodeGen](https://github.com/yonaskolb/XcodeGen) | 2.49.0 | `45ad520d50c26f42b0f4e823e8dd5e18e3ae27c9` | MIT, [XcodeGen/LICENSE](XcodeGen/LICENSE) | Patches 0002, 0003, 0004 |
| XcodeProj | [tuist/XcodeProj](https://github.com/tuist/XcodeProj) | 9.17.8 | `a97494b14b5ba3184b48c050d034c7534356e0ae` | MIT, [XcodeProj/LICENSE.md](XcodeProj/LICENSE.md) | Nothing |
| PathKit | [kylef/PathKit](https://github.com/kylef/PathKit) | 1.0.1 | `3bfd2737b700b9a36565a8c94f4ad2b050a5e574` | BSD 2-Clause, [PathKit/LICENSE](PathKit/LICENSE) | Patch 0001 |

Only library sources are copied:

- **XcodeGen**: the targets `ProjectSpec`, `XcodeGenKit` and `XcodeGenCore`. The command-line targets and the tests are left out. The `SettingPresets` YAML files are not copied as files; `Scripts/vendor.sh` turns them into `XcodeGenKit/EmbeddedSettingPresets.swift`.
- **XcodeProj**: the target `XcodeProj`.
- **PathKit**: its single source file.

Each `Package.swift` in this directory is written by `Scripts/vendor.sh`, not copied from upstream. The dependency versions in them follow XcodeGen's own `Package.resolved`, so that a spec loads here the way it does in the released `xcodegen` binary. Yams is the exception: XcodeGen pins 5.0.1, and this repository uses 6.3.0 (see patch 0004).

## Why

`swift-build-doctor` ships as one statically linked executable per platform. On Linux that means linking against musl with the Swift static Linux SDK. Two of the packages do not compile against musl as released, and one behaviour of the released `xcodegen` binary has to be preserved:

- **PathKit** imports Glibc unconditionally on Linux and uses `GLOB_BRACE`, a GNU extension that musl does not have. Its last release was in 2021.
- **XcodeGen** uses `GLOB_BRACE` as well, and looks for its setting presets in files next to the executable or in a resource bundle. A single-file executable has neither.
- **XcodeProj** needs no change. It is vendored because it depends on PathKit by URL. If the patched PathKit were supplied by path while XcodeProj still asked for it by URL, SwiftPM would see two packages with one identity. It accepts that with a warning today and says it will reject it in a future version. With XcodeProj vendored, every reference to PathKit is by path.

## Patches

| Patch | Applies to | What it changes | Why |
| --- | --- | --- | --- |
| `0001-pathkit-musl.patch` | PathKit | Imports Musl when Glibc is not available, and defines `GLOB_BRACE` as 0 there. | PathKit does not compile against musl otherwise. PathKit's own `glob` does not expand braces on musl; XcodeGen does not rely on it for that. |
| `0002-xcodegen-glob-musl.patch` | XcodeGen, `XcodeGenCore/Glob.swift` | On musl, drops `GLOB_BRACE` and expands `{a,b}` alternatives in Swift before calling `glob`. Other platforms are unchanged. | Keeps brace patterns in specs working in the static Linux binary. |
| `0003-xcodegen-embedded-setting-presets.patch` | XcodeGen, `XcodeGenKit/SettingsBuilder.swift` | Reads setting presets from `EmbeddedSettingPresets.swift` instead of searching the file system and resource bundles. | The executable is installed as a single file, with nothing next to it. |
| `0004-xcodegen-yaml-repeated-keys.patch` | XcodeGen, `ProjectSpec/Yaml.swift` | Before a spec is parsed, removes all but the last occurrence of a key that a mapping repeats. | The released `xcodegen` binary is built with Yams 5.0.1, which accepts a repeated key and keeps the last value. Yams 5.2 and later reject it, and no Yams version that accepts it compiles against musl. A spec that XcodeGen loads must load here too. Only block-style keys that start their line are handled; any other repeated key is reported as an error. |

Patches 0002 and 0004 are covered by `Tests/VendorTests`.

## Upgrading

1. In `Scripts/vendor.sh`, change the version and the commit of the package. The XcodeProj version must be the one XcodeGen pins in its `Package.swift`.
2. Run `Scripts/vendor.sh`. If a patch no longer applies, see below.
3. Compare the dependency versions written into the `Package.swift` files with the new upstream `Package.resolved`, and update the script if they changed.
4. Update the table above, run the tests, and commit `Scripts/vendor.sh`, `Vendor/` and `Package.resolved` together.

To change a patch or fix one that no longer applies:

1. Run `Scripts/vendor.sh --pristine /tmp/pristine` to get the unpatched copies.
2. Edit the file under `Vendor/`.
3. Write the difference to the patch file, for example:

   ```bash
   git diff --no-index /tmp/pristine/Vendor/XcodeGen/Sources/ProjectSpec/Yaml.swift \
       Vendor/XcodeGen/Sources/ProjectSpec/Yaml.swift \
     | sed 's|/tmp/pristine/Vendor|/Vendor|g' > Vendor/patches/0004-xcodegen-yaml-repeated-keys.patch
   ```

4. Run `Scripts/vendor.sh --check`.

## Distributing executables

An executable built from this repository contains code from all three packages. PathKit's BSD license requires its copyright notice to accompany binary distributions, so release archives must include the three license files alongside this repository's own.
