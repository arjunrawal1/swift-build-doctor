#!/bin/bash
# Clean-directory npm wrapper smoke test:
# Packs the main `swift-doctor` package and the matching platform binary package
# with a staged executable, installs both offline in a fresh temp directory, runs
# `./node_modules/.bin/swift-doctor --json` against a fixture, and validates the
# emitted JSON against Schemas/report.schema.json.
#
#   Scripts/npm-smoke-test.sh [path/to/swift-doctor]
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
binary=${1:-$root/dist/swift-doctor-linux-x86_64}
if [ ! -x "$binary" ]; then
  echo "error: executable not found at $binary" >&2
  exit 1
fi
binary=$(cd "$(dirname "$binary")" && pwd)/$(basename "$binary")

os=$(uname -s)
arch=$(uname -m)
case "$os:$arch" in
  Darwin:*) plat_dir="swift-doctor-darwin"; plat_pkg="@swift-doctor/darwin" ;;
  Linux:x86_64) plat_dir="swift-doctor-linux-x64"; plat_pkg="@swift-doctor/linux-x64" ;;
  Linux:aarch64|Linux:arm64) plat_dir="swift-doctor-linux-arm64"; plat_pkg="@swift-doctor/linux-arm64" ;;
  *) echo "error: unsupported platform $os/$arch" >&2; exit 1 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Stage clean copies of both packages in $work/stage so the repo tree stays untouched.
mkdir -p "$work/stage/main" "$work/stage/plat/bin" "$work/tarballs" "$work/install"
cp -R "$root/npm/swift-doctor/." "$work/stage/main/"
cp -R "$root/npm/$plat_dir/." "$work/stage/plat/"
cp "$root/README.md" "$work/stage/main/README.md"
cp "$root/LICENSE" "$work/stage/main/LICENSE"
cp "$root/LICENSE" "$work/stage/plat/LICENSE"
cp "$root/THIRD_PARTY_LICENSES.txt" "$work/stage/plat/THIRD_PARTY_LICENSES.txt"
cp "$binary" "$work/stage/plat/bin/swift-doctor"
chmod +x "$work/stage/plat/bin/swift-doctor" "$work/stage/main/bin/swift-doctor.js"

# Pack platform package first, then point main package optionalDependencies at the local tarball
# so `npm install --offline` resolves everything in an isolated clean directory with zero network.
plat_tgz=$(cd "$work/stage/plat" && npm pack --quiet --pack-destination "$work/tarballs" | tail -n 1)
plat_files=$(tar -tzf "$work/tarballs/$plat_tgz")
for required_file in "package/LICENSE" "package/THIRD_PARTY_LICENSES.txt"; do
  if ! grep -Fxq "$required_file" <<<"$plat_files"; then
    echo "error: platform tarball $plat_tgz is missing $required_file" >&2
    exit 1
  fi
done
node -e '
  const fs = require("node:fs");
  const pkgPath = process.argv[1];
  const platPkg = process.argv[2];
  const tgzPath = process.argv[3];
  const pkg = JSON.parse(fs.readFileSync(pkgPath, "utf8"));
  pkg.optionalDependencies = { [platPkg]: `file:${tgzPath}` };
  fs.writeFileSync(pkgPath, JSON.stringify(pkg, null, 2) + "\n");
' "$work/stage/main/package.json" "$plat_pkg" "$work/tarballs/$plat_tgz"

main_tgz=$(cd "$work/stage/main" && npm pack --quiet --pack-destination "$work/tarballs" | tail -n 1)
main_files=$(tar -tzf "$work/tarballs/$main_tgz")
for required_file in "package/README.md" "package/LICENSE" "package/bin/swift-doctor.js"; do
  if ! grep -Fxq "$required_file" <<<"$main_files"; then
    echo "error: main tarball $main_tgz is missing $required_file" >&2
    exit 1
  fi
done
echo "ok    packed swift-doctor tarball includes README.md and LICENSE"

cd "$work/install"
cat > package.json <<'JSON'
{
  "name": "swift-doctor-smoke-consumer",
  "private": true,
  "version": "1.0.0"
}
JSON

npm install --silent --no-audit --no-fund --prefer-offline "$work/tarballs/$plat_tgz" "$work/tarballs/$main_tgz"

export SWIFT_DOCTOR_CACHE="$work/cache"
export NO_COLOR=1

ver_out=$("$work/install/node_modules/.bin/swift-doctor" --version)
echo "ok    npx/npm launcher --version => $ver_out"

json_out=$("$work/install/node_modules/.bin/swift-doctor" "$root/Fixtures/projects/build-issues" --scheme Harbor --json --blocking none)

# Validate JSON output against Schemas/report.schema.json contract.
node -e '
  const fs = require("node:fs");
  const schema = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  const report = JSON.parse(process.argv[2]);

  for (const key of schema.required) {
    if (!(key in report)) {
      throw new Error(`Missing required top-level key: ${key}`);
    }
  }
  if (report.schemaVersion !== 1) throw new Error(`Expected schemaVersion 1, got ${report.schemaVersion}`);
  if (report.ok !== true) throw new Error(`Expected ok: true, got ${report.ok}`);
  if (!Array.isArray(report.schemes) || report.schemes.length !== 1) {
    throw new Error("Expected 1 scheme entry");
  }
  const schemeSchema = schema.properties.schemes.items;
  for (const key of schemeSchema.required) {
    if (!(key in report.schemes[0])) {
      throw new Error(`Missing required scheme key: ${key}`);
    }
  }
  for (const key of schema.properties.summary.required) {
    if (!(key in report.summary)) {
      throw new Error(`Missing required summary key: ${key}`);
    }
  }
  const diagRequired = schema.$defs.diagnostic.required;
  for (const diag of report.diagnostics) {
    for (const key of diagRequired) {
      if (!(key in diag)) {
        throw new Error(`Missing required diagnostic key: ${key}`);
      }
    }
  }
  if (typeof report.summary.score !== "number" || report.summary.score < 0 || report.summary.score > 100) {
    throw new Error(`Invalid summary.score: ${report.summary.score}`);
  }
  console.log(`ok    npm-installed swift-doctor emitted schema-valid JSON (score ${report.summary.score}, ${report.diagnostics.length} diagnostics)`);
' "$root/Schemas/report.schema.json" "$json_out"
