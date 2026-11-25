#!/bin/bash
# Updates Sources/DoctorCore/Version.swift to embed a clean semver release version
# (e.g. `Scripts/set-version.sh v0.1.1` writes `"0.1.1"`).
set -euo pipefail

raw=${1:?usage: Scripts/set-version.sh <version-or-tag>}
version=${raw#v}
if [ -z "$version" ]; then
  echo "error: empty version string" >&2
  exit 2
fi

root=$(cd "$(dirname "$0")/.." && pwd)
cat > "$root/Sources/DoctorCore/Version.swift" <<EOF
public enum SwiftDoctor {
    /// The version reported by \`swift-doctor --version\`.
    public static let version = "${version}"
}
EOF
echo "Set SwiftDoctor.version = \"${version}\""
