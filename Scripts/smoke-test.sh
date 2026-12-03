#!/bin/bash
# Runs an executable against the fixtures and compares what it prints with
# Fixtures/expected. The unit tests make the same comparison through the
# library; this script makes it through the command line, which is the only
# way to check the statically linked Linux executable.
#
#   Scripts/smoke-test.sh path/to/swift-build-doctor
#
# The cases must match the list in Tests/DoctorCoreTests/GoldenOutputTests.swift.
set -euo pipefail

binary=${1:?usage: Scripts/smoke-test.sh path/to/swift-build-doctor}
binary=$(cd "$(dirname "$binary")" && pwd)/$(basename "$binary")
root=$(cd "$(dirname "$0")/.." && pwd)
projects=$root/Fixtures/projects
expected=$root/Fixtures/expected

# A cache of its own, so that every manifest is evaluated by this executable.
export SWIFT_BUILD_DOCTOR_CACHE
SWIFT_BUILD_DOCTOR_CACHE=$(mktemp -d)
trap 'rm -rf "$SWIFT_BUILD_DOCTOR_CACHE"' EXIT

failures=0

# check <expected file> <arguments...>
check() {
  local file=$expected/$1
  shift
  if "$binary" "$@" | diff -u "$file" - ; then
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
      report.txt) check "$prefix.$kind" "${common[@]}" ;;
      report.json) check "$prefix.$kind" "${common[@]}" --format json ;;
      modules.txt) check "$prefix.$kind" model "${common[@]}" --list modules ;;
      packages.txt) check "$prefix.$kind" model "${common[@]}" --list packages ;;
      files.txt) check "$prefix.$kind" model "${common[@]}" --list files ;;
      model.json) check "$prefix.$kind" model "${common[@]}" --format json ;;
      *) echo "unknown output kind: $kind" >&2; exit 2 ;;
    esac
  done
}

outputs sample-app Sample sample-app/Sample report.txt report.json modules.txt packages.txt files.txt model.json
outputs sample-app Everything sample-app/Everything report.txt files.txt
outputs sample-app Sample sample-app/Sample.Sample.xcodeproj report.txt files.txt -- --project "$projects/sample-app/Sample.xcodeproj"
outputs synchronized-folders Notes synchronized-folders/Notes report.txt modules.txt files.txt
outputs spec-brace-globs Tool spec-brace-globs/Tool report.txt files.txt
outputs spec-repeated-keys App spec-repeated-keys/App report.txt
outputs nested-checkout-package App nested-checkout-package/App report.txt modules.txt packages.txt

# Errors: exit code 2, a message on standard error, and JSON that says so when asked.
status=0
"$binary" "$projects/sample-app" --scheme Nope >/dev/null 2>&1 || status=$?
if [ "$status" = 2 ]; then
  echo "ok    an unknown scheme exits with 2"
else
  echo "FAIL  an unknown scheme exits with $status, expected 2"
  failures=$((failures + 1))
fi
output=$("$binary" "$projects/sample-app" --scheme Nope --format json 2>/dev/null || true)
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
