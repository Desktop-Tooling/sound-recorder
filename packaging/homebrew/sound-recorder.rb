class SoundRecorder < Formula
  desc "Modern D + Dew/DUI sound recorder with SPL waveform card grid and lock-free rename"
  homepage "https://github.com/Desktop-Tooling/sound-recorder"
  version "0.1.0"
  license "MIT"

  on_macos do
    if Hardware::CPU.arm?
      url "https://github.com/Desktop-Tooling/sound-recorder/releases/download/v#{version}/sound-recorder-#{version}-macos-arm64.zip"
      sha256 "REPLACE_WITH_SHA256_MACOS_ARM64"
    end
  end

  on_linux do
    url "https://github.com/Desktop-Tooling/sound-recorder/releases/download/v#{version}/sound-recorder-#{version}-linux-x64.zip"
    sha256 "REPLACE_WITH_SHA256_LINUX_X64"
  end

  def install
    bin.install "sound-recorder"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/sound-recorder version")
  end
end
