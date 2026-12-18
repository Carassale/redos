# Homebrew cask for the Carassale/homebrew-redos tap: `brew install --cask carassale/redos/redos`.
# The release workflow rewrites version and sha256 (scripts/update-cask.sh); see packaging/homebrew/README.md.
cask "redos" do
  version "0.26.0"
  sha256 :no_check

  url "https://github.com/Carassale/redos/releases/download/v#{version}/RedOS-#{version}.dmg"
  name "RedOS"
  desc "Voice and screen assistant for the menu bar, local first, in Italian and English"
  homepage "https://github.com/Carassale/redos"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Sparkle updates the app in place.
  auto_updates true
  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "RedOS.app"

  uninstall quit: "dev.redos.RedOS"

  zap trash: [
    "~/Library/Application Support/RedOS",
    "~/Library/Caches/dev.redos.RedOS",
    "~/Library/HTTPStorages/dev.redos.RedOS",
    "~/Library/Preferences/dev.redos.RedOS.plist",
  ]
end
