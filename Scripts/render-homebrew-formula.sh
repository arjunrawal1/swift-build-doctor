#!/bin/bash
# Renders Formula/swift-doctor.rb from a release version and tarball SHA-256 checksums.
#
#   Scripts/render-homebrew-formula.sh \
#     --version 0.2.0 \
#     --macos-sha256 <sha256> \
#     --linux-x64-sha256 <sha256> \
#     --linux-arm64-sha256 <sha256> \
#     [--out Formula/swift-doctor.rb]
set -euo pipefail

version=""
macos_sha=""
linux_x64_sha=""
linux_arm64_sha=""
out=""

while [ $# -gt 0 ]; do
  case "$1" in
    --version) version=${2:?}; shift 2 ;;
    --macos-sha256) macos_sha=${2:?}; shift 2 ;;
    --linux-x64-sha256) linux_x64_sha=${2:?}; shift 2 ;;
    --linux-arm64-sha256) linux_arm64_sha=${2:?}; shift 2 ;;
    --out) out=${2:?}; shift 2 ;;
    *) echo "error: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

version=${version#v}
: "${version:?--version is required}"
: "${macos_sha:?--macos-sha256 is required}"
: "${linux_x64_sha:?--linux-x64-sha256 is required}"
: "${linux_arm64_sha:?--linux-arm64-sha256 is required}"

formula=$(cat <<EOF
class SwiftDoctor < Formula
  desc "Local, offline-by-default 6-pillar health diagnostic CLI for Swift and Xcode"
  homepage "https://arjunrawal1.github.io/swift-doctor/"
  version "${version}"
  license "MIT"

  on_macos do
    url "https://github.com/arjunrawal1/swift-doctor/releases/download/v${version}/swift-doctor-macos-universal.tar.gz"
    sha256 "${macos_sha}"
  end

  on_linux do
    if Hardware::CPU.intel?
      url "https://github.com/arjunrawal1/swift-doctor/releases/download/v${version}/swift-doctor-linux-x86_64.tar.gz"
      sha256 "${linux_x64_sha}"
    elsif Hardware::CPU.arm?
      url "https://github.com/arjunrawal1/swift-doctor/releases/download/v${version}/swift-doctor-linux-aarch64.tar.gz"
      sha256 "${linux_arm64_sha}"
    end
  end

  def install
    bin.install "swift-doctor"
    prefix.install "LICENSE", "THIRD_PARTY_LICENSES.txt"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/swift-doctor --version")
    rules_output = shell_output("#{bin}/swift-doctor rules list --no-color")
    assert_match "build/third-party-source", rules_output
    assert_match "security/hardcoded-secret", rules_output
  end
end
EOF
)

if [ -n "$out" ]; then
  mkdir -p "$(dirname "$out")"
  printf '%s\n' "$formula" > "$out"
else
  printf '%s\n' "$formula"
fi
