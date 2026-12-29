#!/usr/bin/env bash
# Makes what the iPhone app's Xcode project needs, and generates it as
# apps/ios/EnzignRunner.xcodeproj with the pinned XcodeGen. macOS only.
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
  if ! command -v go >/dev/null; then
    # The one in server/go.mod. GitHub's Macs come without any.
    go=1.27.5
    case "$(uname -m)" in
      arm64) name=go$go.darwin-arm64 sha256=fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0 ;;
      *) name=go$go.darwin-amd64 sha256=830cfc7aa9cac957f03908131bee2a0e0e5d5b22f1596e2b5dcdd8740e1ee597 ;;
    esac
    if [ ! -x "out/tools/$name/go/bin/go" ]; then
      mkdir -p "out/tools/$name"
      curl -fsSL -o "out/tools/$name.tar.gz" "https://go.dev/dl/$name.tar.gz"
      echo "$sha256  out/tools/$name.tar.gz" | shasum -a 256 -c - >/dev/null
      tar -xzf "out/tools/$name.tar.gz" -C "out/tools/$name"
    fi
    export PATH="$PWD/out/tools/$name/go/bin:$PATH"
  fi
  tools/build-tunnel.sh "$library"
  echo "$now" >"$library.made-from"
fi

"$tool" generate --spec apps/ios/project.yml --quiet
