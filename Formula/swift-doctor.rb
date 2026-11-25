class SwiftDoctor < Formula
  desc "Local, offline-by-default 6-pillar health diagnostic CLI for Swift and Xcode"
  homepage "https://github.com/arjunrawal1/swift-doctor"
  version "0.1.0"
  license "MIT"

  on_macos do
    url "https://github.com/arjunrawal1/swift-doctor/releases/download/v0.1.0/swift-doctor-macos-universal.tar.gz"
    sha256 "PLACEHOLDER_MACOS_UNIVERSAL_SHA256"
  end

  on_linux do
    if Hardware::CPU.intel?
      url "https://github.com/arjunrawal1/swift-doctor/releases/download/v0.1.0/swift-doctor-linux-x86_64.tar.gz"
      sha256 "PLACEHOLDER_LINUX_X86_64_SHA256"
    elsif Hardware::CPU.arm?
      url "https://github.com/arjunrawal1/swift-doctor/releases/download/v0.1.0/swift-doctor-linux-aarch64.tar.gz"
      sha256 "PLACEHOLDER_LINUX_AARCH64_SHA256"
    end
  end

  def install
    bin.install "swift-doctor"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/swift-doctor --version")
    rules_output = shell_output("#{bin}/swift-doctor rules list --no-color")
    assert_match "build/third-party-source", rules_output
    assert_match "security/hardcoded-secret", rules_output
  end
end
