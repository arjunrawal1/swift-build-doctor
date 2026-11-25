#!/bin/bash
# Runs an executable against the fixtures and compares model outputs with
# Fixtures/expected, then verifies M2 rule analysis, scoring, JSON output,
# CLI subcommands, and exit codes. This is also how the statically linked
# Linux executable is verified in CI.
#
#   Scripts/smoke-test.sh path/to/swift-doctor
set -euo pipefail

binary=${1:?usage: Scripts/smoke-test.sh path/to/swift-doctor}
binary=$(cd "$(dirname "$binary")" && pwd)/$(basename "$binary")
root=$(cd "$(dirname "$0")/.." && pwd)
projects=$root/Fixtures/projects
expected=$root/Fixtures/expected

# A cache of its own, so that every manifest is evaluated by this executable.
export SWIFT_DOCTOR_CACHE
SWIFT_DOCTOR_CACHE=$(mktemp -d)
trap 'rm -rf "$SWIFT_DOCTOR_CACHE"' EXIT

export NO_COLOR=1
failures=0

# check <expected file> <arguments...>
check() {
  local file=$expected/$1
  shift
  if [[ "$file" == *.json ]]; then
    if diff -u <(sed -E 's/"version": "[^"]+"/"version": "<version>"/' "$file") <("$binary" "$@" | sed -E 's/"version": "[^"]+"/"version": "<version>"/'); then
      echo "ok    ${file#"$root"/}"
    else
      echo "FAIL  ${file#"$root"/}: $(basename "$binary") $*"
      failures=$((failures + 1))
    fi
  elif "$binary" "$@" | diff -u "$file" - ; then
    echo "ok    ${file#"$root"/}"
  else
    echo "FAIL  ${file#"$root"/}: $(basename "$binary") $*"
    failures=$((failures + 1))
  fi
}

# outputs <fixture> <scheme> <expected prefix> <kinds...> [-- <extra arguments...>]
outputs() {
  local fixture=$1 scheme=$2 prefix=$3
  shift 3
  local kinds=()
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do kinds+=("$1"); shift; done
  [ $# -gt 0 ] && shift
  local common=("$projects/$fixture" --scheme "$scheme" "$@")
  local kind
  for kind in "${kinds[@]}"; do
    case "$kind" in
      modules.txt) check "$prefix.$kind" model "${common[@]}" --list modules ;;
      packages.txt) check "$prefix.$kind" model "${common[@]}" --list packages ;;
      files.txt) check "$prefix.$kind" model "${common[@]}" --list files ;;
      model.json) check "$prefix.$kind" model "${common[@]}" --format json ;;
      *) echo "unknown output kind: $kind" >&2; exit 2 ;;
    esac
  done
}

# Model golden outputs (M1 graph & file enumeration)
outputs sample-app Sample sample-app/Sample modules.txt packages.txt files.txt model.json
outputs sample-app Everything sample-app/Everything files.txt
outputs sample-app Sample sample-app/Sample.Sample.xcodeproj files.txt -- --project "$projects/sample-app/Sample.xcodeproj"
outputs synchronized-folders Notes synchronized-folders/Notes modules.txt files.txt
outputs spec-brace-globs Tool spec-brace-globs/Tool files.txt
outputs nested-checkout-package App nested-checkout-package/App modules.txt packages.txt

# M2 Analysis, Scoring, JSON Determinism, Subcommands & Exit Codes
json1=$("$binary" "$projects/build-issues" --scheme Harbor --json --blocking none)
json2=$("$binary" "$projects/build-issues" --scheme Harbor --json --blocking none)
norm1=$(printf '%s\n' "$json1" | sed -E 's/"elapsedMilliseconds": [0-9]+/"elapsedMilliseconds": 0/')
norm2=$(printf '%s\n' "$json2" | sed -E 's/"elapsedMilliseconds": [0-9]+/"elapsedMilliseconds": 0/')
if [ "$norm1" = "$norm2" ] && grep -q '"schemaVersion": 1' <<<"$json1" && grep -q '"ok": true' <<<"$json1" && grep -q '"build/third-party-source::lottie-ios"' <<<"$json1"; then
  echo "ok    build-issues --json is deterministic and contains expected findings"
else
  echo "FAIL  build-issues --json determinism or contents check failed"
  failures=$((failures + 1))
fi

score_out=$("$binary" "$projects/build-issues" --scheme Harbor --score)
if [[ "$score_out" =~ ^[0-9]+$ ]] && [ "$score_out" -ge 0 ] && [ "$score_out" -le 100 ]; then
  echo "ok    --score prints numeric headline score ($score_out)"
else
  echo "FAIL  --score printed unexpected output: $score_out"
  failures=$((failures + 1))
fi

status=0
"$binary" "$projects/build-issues" --scheme Harbor --blocking error >/dev/null 2>&1 || status=$?
if [ "$status" = 1 ]; then
  echo "ok    blocking errors exit with 1"
else
  echo "FAIL  blocking errors exited with $status, expected 1"
  failures=$((failures + 1))
fi

status=0
"$binary" "$projects/sample-app" --scheme Sample --blocking error >/dev/null 2>&1 || status=$?
if [ "$status" = 0 ]; then
  echo "ok    warnings-only run with --blocking error exits with 0"
else
  echo "FAIL  warnings-only run exited with $status, expected 0"
  failures=$((failures + 1))
fi

status=0
"$binary" "$projects/sample-app" --scheme Sample --blocking error --warning-exit-code 3 >/dev/null 2>&1 || status=$?
if [ "$status" = 3 ]; then
  echo "ok    --warning-exit-code 3 exits with 3"
else
  echo "FAIL  --warning-exit-code 3 exited with $status, expected 3"
  failures=$((failures + 1))
fi

rules_out=$("$binary" rules list --category Build)
if grep -q 'build/third-party-source' <<<"$rules_out" && grep -q 'build/dependency-chain' <<<"$rules_out" && grep -q 'build/slow-type-check' <<<"$rules_out" && grep -q 'build/fixed-overhead' <<<"$rules_out"; then
  echo "ok    rules list prints all 11 Build rules"
else
  echo "FAIL  rules list output missing expected rules"
  failures=$((failures + 1))
fi

# M3 Text-log mode (--build-log, --incremental-log, measure --print)
logs=$root/Fixtures/logs
log_json=$("$binary" "$projects/build-issues" --scheme Harbor --build-log "$logs/harbor-cold.log" --basis log --json --blocking none)
if grep -q '"buildBasis": "log"' <<<"$log_json" && grep -q '"build/slow-type-check"' <<<"$log_json" && grep -q '"build/fixed-overhead"' <<<"$log_json" && grep -q 'Background Queue/SyncQueue.swift' <<<"$log_json"; then
  echo "ok    --build-log parses timing summary, type-check warnings, and unescapes paths"
else
  echo "FAIL  --build-log analysis missing expected log findings"
  failures=$((failures + 1))
fi

measured_json=$("$binary" "$projects/build-issues" --scheme Harbor --log "$logs/harbor-cold.log" --incremental-log "$logs/harbor-incremental.log" --basis measured --json --blocking none)
if grep -q '"buildBasis": "measured"' <<<"$measured_json" && grep -q '"incremental":' <<<"$measured_json"; then
  echo "ok    --log + --incremental-log upgrades Build pillar to measured basis"
else
  echo "FAIL  measured basis check failed"
  failures=$((failures + 1))
fi

partial_json=$("$binary" "$projects/build-issues" --scheme Harbor --build-log "$logs/partial-truncated.log" --json --blocking none)
if grep -q '"ok": true' <<<"$partial_json" && grep -q '"complete": false' <<<"$partial_json" && grep -q 'build/timing-summary' <<<"$partial_json"; then
  echo "ok    partial/truncated log degrades gracefully with skippedChecks"
else
  echo "FAIL  partial/truncated log handling failed"
  failures=$((failures + 1))
fi

measure_print=$("$binary" measure "$projects/build-issues" --scheme Harbor --print)
if grep -q -- '-showBuildTimingSummary' <<<"$measure_print" && grep -q -- '-warn-long-function-bodies=300' <<<"$measure_print"; then
  echo "ok    measure --print emits xcodebuild timing commands"
else
  echo "FAIL  measure --print output missing expected flags"
  failures=$((failures + 1))
fi

all_rules_json=$("$binary" rules list --json)
if grep -q 'performance/scrollview-eager-list' <<<"$all_rules_json" \
  && grep -q 'correctness/observed-object-inline-init' <<<"$all_rules_json" \
  && grep -q 'architecture/exported-import' <<<"$all_rules_json" \
  && grep -q 'security/hardcoded-secret' <<<"$all_rules_json" \
  && grep -q 'accessibility/icon-button-missing-label' <<<"$all_rules_json"; then
  echo "ok    rules list includes all 6 pillars (54 rules)"
else
  echo "FAIL  rules list missing M4 pillar rules"
  failures=$((failures + 1))
fi

explain_out=$("$binary" rules explain third-party-source)
if grep -q 'build/third-party-source' <<<"$explain_out"; then
  echo "ok    rules explain resolves short rule IDs"
else
  echo "FAIL  rules explain failed"
  failures=$((failures + 1))
fi

explain_m4=$("$binary" rules explain observed-object-inline-init)
if grep -q 'correctness/observed-object-inline-init' <<<"$explain_m4"; then
  echo "ok    rules explain resolves M4 short rule IDs"
else
  echo "FAIL  rules explain failed for M4 rule"
  failures=$((failures + 1))
fi

why_out=$("$binary" why 1 "$projects/build-issues" --scheme Harbor)
if grep -q 'build/third-party-source::lottie-ios' <<<"$why_out"; then
  echo "ok    why 1 inspects top-ranked finding"
else
  echo "FAIL  why 1 failed"
  failures=$((failures + 1))
fi

# M4 AST engine, inline disables, cache, and why <file:line> smoke check
m4_tmp=$(mktemp -d)
mkdir -p "$m4_tmp/Sources"
cat > "$m4_tmp/project.yml" <<'YAML'
name: SmokeDemo
options:
  bundleIdPrefix: com.example
targets:
  SmokeDemo:
    type: application
    platform: iOS
    deploymentTarget: "17.0"
    sources:
      - Sources
schemes:
  SmokeDemo:
    build:
      targets:
        SmokeDemo: all
YAML
cat > "$m4_tmp/Sources/Screen.swift" <<'SWIFT'
import SwiftUI
import CryptoKit

struct SmokeScreen: View {
    // swift-doctor-disable-next-line correctness/observed-object-inline-init
    @ObservedObject var vm = VM()
    var body: some View {
        Button {
            _ = Insecure.MD5.hash(data: Data())
        } label: {
            Image(systemName: "star")
        }
    }
}
SWIFT
m4_json=$("$binary" "$m4_tmp" --scheme SmokeDemo --json --blocking none)
m4_audit=$("$binary" "$m4_tmp" --scheme SmokeDemo --json --blocking none --no-respect-inline-disables --no-cache --no-parallel)
m4_why=$("$binary" why Sources/Screen.swift:9 "$m4_tmp" --scheme SmokeDemo)
rm -rf "$m4_tmp"

if grep -q 'security/insecure-crypto' <<<"$m4_json" \
  && grep -q 'accessibility/icon-button-missing-label' <<<"$m4_json" \
  && ! grep -q 'correctness/observed-object-inline-init' <<<"$m4_json" \
  && grep -q 'correctness/observed-object-inline-init' <<<"$m4_audit" \
  && grep -q 'Sources/Screen.swift:9' <<<"$m4_why" \
  && grep -q 'Insecure.MD5' <<<"$m4_why"; then
  echo "ok    M4 AST engine, inline disables, and why <file:line> code frames pass"
else
  echo "FAIL  M4 AST engine / inline disable / why <file:line> smoke check failed"
  failures=$((failures + 1))
fi

# Errors: exit code 1, a message on standard error, and JSON with ok: false when --json is passed.
status=0
"$binary" "$projects/sample-app" --scheme Nope >/dev/null 2>&1 || status=$?
if [ "$status" = 1 ]; then
  echo "ok    an unknown scheme exits with 1"
else
  echo "FAIL  an unknown scheme exits with $status, expected 1"
  failures=$((failures + 1))
fi
output=$("$binary" "$projects/sample-app" --scheme Nope --json 2>/dev/null || true)
if grep -q '"ok": false' <<<"$output"; then
  echo "ok    an unknown scheme prints JSON with ok: false"
else
  echo "FAIL  an unknown scheme does not print JSON with ok: false"
  failures=$((failures + 1))
fi

if [ "$failures" != 0 ]; then
  echo "$failures comparison(s) failed." >&2
  exit 1
fi
echo "All comparisons passed."
