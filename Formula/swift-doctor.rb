class SwiftDoctor < Formula
  desc "Local, offline-by-default 6-pillar health diagnostic CLI for Swift and Xcode"
  homepage "https://arjunrawal1.github.io/swift-doctor/"
  version "0.2.0"
  license "MIT"

  on_macos do
    url "https://github.com/arjunrawal1/swift-doctor/releases/download/v0.2.0/swift-doctor-macos-universal.tar.gz"
    sha256 "60a847a60898398d1f4ef1dc9326c5fac916b954f544f583994d368eb46ed162"
  end

  on_linux do
    if Hardware::CPU.intel?
      url "https://github.com/arjunrawal1/swift-doctor/releases/download/v0.2.0/swift-doctor-linux-x86_64.tar.gz"
      sha256 "199ea3f6817a5d8a8c1825542a610a97d0ee4f533217501273add8a689e1f99f"
    elsif Hardware::CPU.arm?
      url "https://github.com/arjunrawal1/swift-doctor/releases/download/v0.2.0/swift-doctor-linux-aarch64.tar.gz"
      sha256 "3f4ff37b5c2f87cc407e3b4312df41366e3b7da88096390848400914399efb5d"
    end
  end

  def install
    bin.install "swift-doctor"
    prefix.install "THIRD_PARTY_LICENSES.txt" if File.exist?("THIRD_PARTY_LICENSES.txt")
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/swift-doctor --version")
    rules_output = shell_output("#{bin}/swift-doctor rules list --no-color")
    assert_match "build/third-party-source", rules_output
    assert_match "security/hardcoded-secret", rules_output
  end
end
