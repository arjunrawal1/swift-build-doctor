#!/bin/bash
# Builds a release executable and writes it to dist/.
#
#   Scripts/build-release.sh linux-x86_64      statically linked, built with the static Linux SDK
#   Scripts/build-release.sh linux-aarch64     the same, cross-compiled
#   Scripts/build-release.sh macos-universal   arm64 and x86_64 in one file
#
# The Linux builds need the Swift static Linux SDK that matches the toolchain:
# https://www.swift.org/documentation/articles/static-linux-getting-started.html
set -euo pipefail

target=${1:?usage: Scripts/build-release.sh linux-x86_64 | linux-aarch64 | macos-universal}
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

version_backup=""
cleanup_version() {
  if [ -n "$version_backup" ] && [ -f "$version_backup" ]; then
    cp "$version_backup" "$root/Sources/DoctorCore/Version.swift"
    rm -f "$version_backup"
  fi
}
trap cleanup_version EXIT

if [ -n "${SWIFT_DOCTOR_VERSION:-}" ]; then
  version_backup=$(mktemp)
  cp "$root/Sources/DoctorCore/Version.swift" "$version_backup"
  "$root/Scripts/set-version.sh" "$SWIFT_DOCTOR_VERSION"
fi

case "$target" in
  linux-x86_64) flags=(--swift-sdk x86_64-swift-linux-musl) ;;
  linux-aarch64) flags=(--swift-sdk aarch64-swift-linux-musl) ;;
  macos-universal) flags=(--arch arm64 --arch x86_64) ;;
  *) echo "error: unknown target '$target'" >&2; exit 2 ;;
esac

# One scratch directory per target, so that builds for different targets do not evict each other.
flags+=(-c release --product swift-doctor --scratch-path ".build/release-$target")

swift build "${flags[@]}"
built=$(swift build "${flags[@]}" --show-bin-path)/swift-doctor

mkdir -p dist
output=dist/swift-doctor-$target
case "$target" in
  linux-*)
    # llvm-objcopy ships with the Swift toolchain and handles both architectures.
    objcopy=$(dirname "$(readlink -f "$(command -v swift)")")/llvm-objcopy
    if [ ! -x "$objcopy" ]; then
      objcopy=$(command -v llvm-objcopy) || { echo "error: llvm-objcopy not found" >&2; exit 1; }
    fi
    "$objcopy" --strip-all "$built" "$output"
    ;;
  macos-universal)
    cp "$built" "$output"
    strip -x "$output"
    ;;
esac

ls -l "$output"
