class SwiftDoctor < Formula
  desc "Local, offline-by-default 6-pillar health diagnostic CLI for Swift and Xcode"
  homepage "https://arjunrawal1.github.io/swift-doctor/"
  version "0.1.1"
  license "MIT"

  on_macos do
    url "https://github.com/arjunrawal1/swift-doctor/releases/download/v0.1.1/swift-doctor-macos-universal.tar.gz"
    sha256 "c58b820392b47d276e059152e8c7d18d8569131ce97c4f1f9612072ecde19ac4"
  end

  on_linux do
    if Hardware::CPU.intel?
      url "https://github.com/arjunrawal1/swift-doctor/releases/download/v0.1.1/swift-doctor-linux-x86_64.tar.gz"
      sha256 "db06eeb78e3d17a5166125cf43d8d8fb3ec3c2201c65b3a222b1d68efdc71fa5"
    elsif Hardware::CPU.arm?
      url "https://github.com/arjunrawal1/swift-doctor/releases/download/v0.1.1/swift-doctor-linux-aarch64.tar.gz"
      sha256 "db5e822d72696cee16e76106eb8690c062ce576d6b6dd633972a35078b7c77b7"
    end
  end

  def install
    bin.install "swift-doctor"
    prefix.install "LICENSE", "THIRD_PARTY_LICENSES.txt" if File.exist?("THIRD_PARTY_LICENSES.txt")
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/swift-doctor --version")
    rules_output = shell_output("#{bin}/swift-doctor rules list --no-color")
    assert_match "build/third-party-source", rules_output
    assert_match "security/hardcoded-secret", rules_output
  end
end
