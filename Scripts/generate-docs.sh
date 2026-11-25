#!/bin/bash
# Generates the deterministic static documentation site in docs/ directly from
# RuleRegistry.default (all 54 rules + llms.txt + JSON Schemas + corpus table).
#
#   Scripts/generate-docs.sh [path/to/swift-doctor]
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
binary=${1:-}
if [ -z "$binary" ]; then
  swift build --product swift-doctor >/dev/null
  binary="$(swift build --show-bin-path)/swift-doctor"
fi

rm -rf "$root/docs"
"$binary" rules export-docs --out "$root/docs" --schemas "$root/Schemas"
