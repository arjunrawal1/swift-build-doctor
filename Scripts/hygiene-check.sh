#!/bin/bash
# Repository hygiene guard run in CI and locally before cutting releases.
# Verifies zero private/employer references, no placeholder checksums, valid
# docs/schema URLs, and presence of required agent skill & license files.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

failures=0

fail() {
  echo "FAIL  $1" >&2
  failures=$((failures + 1))
}

# 1. Zero private/employer references or stray AI attribution markers.
if grep -rnI -E -i 'phiadev|phia-swift|\bphia\b|cursoragent' \
  --exclude-dir=.git --exclude-dir=.build --exclude-dir=dist --exclude-dir=Vendor \
  --exclude=hygiene-check.sh . >/dev/null 2>&1; then
  fail "Found forbidden private/employer or attribution string in working tree"
  grep -rnI -E -i 'phiadev|phia-swift|\bphia\b|cursoragent' \
    --exclude-dir=.git --exclude-dir=.build --exclude-dir=dist --exclude-dir=Vendor \
    --exclude=hygiene-check.sh . >&2 || true
fi

# 2. No PLACEHOLDER checksum strings in Formula/.
if grep -rn 'PLACEHOLDER_' Formula/ >/dev/null 2>&1; then
  fail "Formula/ contains PLACEHOLDER_ strings"
fi

# 3. No stale 404 docs/schema URLs in Sources/, Schemas/, docs/, or README.md.
if grep -rn -E 'arjunrawal1\.github\.io/swift-doctor/(docs/rules|schema/)' Sources/ Schemas/ docs/ README.md >/dev/null 2>&1; then
  fail "Found stale 404 docs or schema URL (/docs/rules or /schema/)"
  grep -rn -E 'arjunrawal1\.github\.io/swift-doctor/(docs/rules|schema/)' Sources/ Schemas/ docs/ README.md >&2 || true
fi

# 4. Required license & agent distribution files exist.
for required in LICENSE THIRD_PARTY_LICENSES.txt skills/swift-doctor/SKILL.md .cursor-plugin/plugin.json; do
  if [ ! -s "$required" ]; then
    fail "Missing or empty required file: $required"
  fi
done

for notice in "PathKit" "XcodeGen" "XcodeProj"; do
  if ! grep -q "$notice" THIRD_PARTY_LICENSES.txt; then
    fail "THIRD_PARTY_LICENSES.txt missing notice for $notice"
  fi
done

if [ "$failures" -ne 0 ]; then
  echo "Hygiene check failed with $failures error(s)." >&2
  exit 1
fi
echo "ok    Repository hygiene checks passed."
