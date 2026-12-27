#!/bin/sh
# Build a distributable DMG: Dipstick.app + an /Applications shortcut, a picture of
# how to get past macOS on the first launch, and the CLI for terminals and agents. hdiutil only -- no packaging dependencies.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

# Build first: reading the version off the previous bundle stamps every image
# with the last release's number.
"$root/scripts/bundle.sh" >/dev/null
version=$(defaults read "$root/build/Dipstick.app/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo dev)
cp -R "$root/build/Dipstick.app" "$stage/"
ln -s /Applications "$stage/Applications"
mkdir "$stage/CLI"
cp "$root/tools/dipstick" "$stage/CLI/dipstick"
cp "$root/scripts/install-login.sh" "$stage/CLI/"
cp "$root/mcp/dipstick-mcp" "$stage/CLI/dipstick-mcp"
cp "$root/assets/first-open-en.png" "$stage/How to open.png"
cp "$root/assets/first-open-ko.png" "$stage/처음 여는 방법.png"
cat > "$stage/CLI/INSTALL.txt" <<'TXT'
The app carries its own copy of the CLI; dragging it into Applications is enough.
For the dipstick command in a terminal, or for agents over MCP:
  mkdir -p ~/.local/bin
  install -m 755 dipstick dipstick-mcp ~/.local/bin/
TXT

out="$root/build/Dipstick-$version.dmg"
rm -f "$out"
hdiutil create -volname "Dipstick" -srcfolder "$stage" -ov -format UDZO "$out" >/dev/null
# The same app and CLI as a zip: what the app updates itself from.
rm "$stage/Applications"
ditto -c -k "$stage" "$root/build/Dipstick-$version.zip"
# Homebrew installs this very file: keep its version and checksum in step.
sum=$(shasum -a 256 "$out" | cut -d' ' -f1)
sed -i '' -e "s/^  version \".*\"/  version \"$version\"/" -e "s/^  sha256 \".*\"/  sha256 \"$sum\"/" "$root/Casks/dipstick.rb"
echo "$out"
