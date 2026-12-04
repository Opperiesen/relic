# Install: brew tap opperiesen/relic https://github.com/Opperiesen/relic
#          brew trust --cask opperiesen/relic/relic
#          brew install --cask relic
# Always fetches the latest release; Sparkle updates the app afterwards.
cask "relic" do
  version :latest
  sha256 :no_check

  url "https://github.com/Opperiesen/relic/releases/latest/download/Relic.zip"
  name "Relic"
  desc "Native client for Minerva Archive: browse, download, seed and copy games"
  homepage "https://github.com/Opperiesen/relic"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Relic.app"

  # The app is ad-hoc signed (no Apple Developer ID), so Gatekeeper would block the first launch.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "Relic.app"], chdir: "{{appdir}}"
  end

  zap trash: [
    "~/Library/Application Support/Relic",
    "~/Library/Preferences/io.github.opperiesen.relic.plist",
  ]
end
