#!/usr/bin/env bash
# Generates apps/ios/EnzignRunner.xcodeproj with the pinned XcodeGen. macOS only.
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
"$tool" generate --spec apps/ios/project.yml --quiet
