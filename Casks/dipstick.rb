cask "dipstick" do
  version "0.18.5"
  sha256 "b3ebc33a7c0d8e27b52153c03ec20c1d58c2a7d7e7ab306ed5413565d5df19f2"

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

  uninstall quit: "dev.blkpark.dipstick"

  zap trash: [
    "~/.config/dipstick",
    "~/.local/share/dipstick",
    "~/Library/LaunchAgents/dev.blkpark.dipstick.plist",
    "~/Library/Preferences/dev.blkpark.dipstick.plist",
  ]

  caveats <<~EOS
    Dipstick is not signed with an Apple developer certificate, so macOS stops
    the first launch. Allow it under System Settings > Privacy & Security >
    Open Anyway.
  EOS
end
