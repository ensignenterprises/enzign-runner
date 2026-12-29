#!/usr/bin/env bash
# Makes what the iPhone app's Xcode project needs, and generates it as
# apps/ios/EnzignRunner.xcodeproj with the pinned XcodeGen. macOS only, with Go.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.49.1
sha256=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
tool=out/tools/xcodegen-$version/xcodegen/bin/xcodegen
if [ ! -x "$tool" ]; then
  mkdir -p "out/tools/xcodegen-$version"
  zip="out/tools/xcodegen-$version.zip"
  curl -fsSL -o "$zip" "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
  echo "$sha256  $zip" | shasum -a 256 -c - >/dev/null
  unzip -q -o "$zip" -d "out/tools/xcodegen-$version"
fi

# The library for reaching a group takes minutes, so it is made again only when
# something in it changed.
library=out/ios/Tunnel.xcframework
now=$(cat server/go.mod server/go.sum server/phone/*.go tools/build-tunnel.sh | shasum -a 256)
if [ ! -d "$library" ] || [ "$(cat "$library.made-from" 2>/dev/null)" != "$now" ]; then
  tools/build-tunnel.sh "$library"
  echo "$now" >"$library.made-from"
fi

"$tool" generate --spec apps/ios/project.yml --quiet
