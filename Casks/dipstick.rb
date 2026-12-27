cask "dipstick" do
  version "0.17.0"
  sha256 "62ae2762a3cb3ac176c6d368be2ca1eb7f20f191b32cf9bada508c7ee0b3e097"

  url "https://github.com/blkpark/dipstick/releases/download/v#{version}/Dipstick-#{version}.dmg"
  name "Dipstick"
  desc "Menu bar gauge for AI coding quotas and system load"
  homepage "https://github.com/blkpark/dipstick"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :ventura

  app "Dipstick.app"
  binary "CLI/dipstick"
  binary "CLI/dipstick-mcp"

  uninstall quit:   "dev.blkpark.dipstick",
            delete: "~/Library/LaunchAgents/dev.blkpark.dipstick.plist"

  zap trash: [
    "~/.config/dipstick",
    "~/.local/share/dipstick",
    "~/Library/Preferences/dev.blkpark.dipstick.plist",
  ]

  caveats <<~EOS
    Dipstick is not signed with an Apple developer certificate, so macOS stops
    the first launch. Allow it under System Settings > Privacy & Security >
    Open Anyway.
  EOS
end
