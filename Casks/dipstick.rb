cask "dipstick" do
  version "0.18.2"
  sha256 "c9cd42f9820ba1fd63ed092430219a0decfa048d9667e743a2d36d73e8f562e1"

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
