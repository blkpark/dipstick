#!/bin/sh
# Installs or updates Dipstick: the menu bar app and the dipstick command.
#   curl -fsSL https://raw.githubusercontent.com/blkpark/dipstick/main/install.sh | sh
# Takes the latest GitHub release, checks it against the SHA-256 GitHub publishes,
# and needs no administrator password. Nothing runs until the whole file has arrived.
set -eu

main() {
  api=https://api.github.com/repos/blkpark/dipstick/releases/latest
  case "$(defaults read -g AppleLanguages 2>/dev/null)" in *ko*) ko=1 ;; *) ko= ;; esac

  [ "$(uname -s)" = Darwin ] || die "macOS에서만 됩니다." "Dipstick needs macOS."
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || die "Apple Silicon(M1 이후) Mac에서만 됩니다." "Dipstick needs an Apple silicon Mac."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || die "macOS 13 이상이 필요합니다." "Dipstick needs macOS 13 or later."

  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT

  say "최신 버전을 찾는 중…" "Looking for the latest version…"
  curl -fsSL "$api" -o "$tmp/release.json" || die "GitHub에 연결하지 못했습니다. 잠시 뒤 다시 해 주세요." "Could not reach GitHub. Try again in a moment."
  version=$(field tag_name | sed 's/^v//')
  i=0
  while name=$(field "assets.$i.name"); do
    [ "$name" = "Dipstick-$version.zip" ] && break
    i=$((i + 1))
  done
  [ -n "$name" ] || die "설치 파일을 찾지 못했습니다." "The release has no file to install."
  sum=$(field "assets.$i.digest" | sed 's/^sha256://')

  say "Dipstick ${version} 받는 중…" "Downloading Dipstick ${version}…"
  curl -fL --progress-bar "https://github.com/blkpark/dipstick/releases/download/v$version/$name" -o "$tmp/$name" || die "내려받지 못했습니다." "The download failed."
  [ "$(shasum -a 256 "$tmp/$name" | cut -d' ' -f1)" = "$sum" ] || die "받은 파일이 GitHub에 올린 것과 다릅니다. 설치하지 않았습니다." "The download does not match its checksum. Nothing was installed."
  ditto -x -k "$tmp/$name" "$tmp/new"
  codesign --verify --deep --strict "$tmp/new/Dipstick.app" || die "받은 앱이 손상되었습니다. 설치하지 않았습니다." "The downloaded app is damaged. Nothing was installed."

  apps=${DIPSTICK_APPS:-/Applications}
  [ -w "$apps" ] || apps="$HOME/Applications"
  bin="$HOME/.local/bin"
  mkdir -p "$apps" "$bin"
  pkill -x Dipstick 2>/dev/null && sleep 1
  if [ -e "$apps/Dipstick.app" ]; then mv "$apps/Dipstick.app" "$tmp/old.app"; fi
  if ! ditto "$tmp/new/Dipstick.app" "$apps/Dipstick.app"; then
    rm -rf "$apps/Dipstick.app"
    if [ -e "$tmp/old.app" ]; then mv "$tmp/old.app" "$apps/Dipstick.app"; fi
    die "${apps} 에 복사하지 못했습니다." "Could not copy to $apps."
  fi
  for tool in dipstick dipstick-mcp; do
    # A link leads to someone's checkout: leave it.
    [ -L "$bin/$tool" ] || install -m 755 "$tmp/new/CLI/$tool" "$bin/$tool"
  done

  open "$apps/Dipstick.app"
  echo
  say "설치 끝. 화면 맨 위 메뉴바에 Dipstick이 나옵니다." "Done. Dipstick is in the menu bar at the top of the screen."
  if ! xcode-select -p >/dev/null 2>&1; then
    say "Apple 명령어 도구가 더 필요합니다. 메뉴바의 Dipstick을 눌러 안내대로 설치해 주세요." "One more thing: Apple's command line tools. Click Dipstick in the menu bar and follow the note there."
  fi
  case ":$PATH:" in
    *":$bin:"*) ;;
    *) say "터미널에서 dipstick 명령을 쓰려면 ~/.zshrc 에 다음 줄을 넣으세요:" "To use the dipstick command in a terminal, add this line to ~/.zshrc:"
       echo '  export PATH="$HOME/.local/bin:$PATH"' ;;
  esac
}

field() { plutil -extract "$1" raw -o - "$tmp/release.json" 2>/dev/null; }
say() { if [ -n "$ko" ]; then echo "$1"; else echo "$2"; fi; }
die() { say "$1" "$2" >&2; exit 1; }

main "$@"
