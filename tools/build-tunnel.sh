#!/usr/bin/env bash
# Makes the apps' library for reaching a group, out of server/phone. It follows
# Enzign Archive's tools/build-transport.sh.
#   tools/build-tunnel.sh OUTPUT.xcframework   for iPhone, on a Mac with Xcode
#   tools/build-tunnel.sh OUTPUT.aar           for Android
# Needs the Go of server/go.mod, and for Android the NDK under $ANDROID_HOME.
set -euo pipefail

out="${1:?usage: tools/build-tunnel.sh OUTPUT.xcframework|OUTPUT.aar}"
root="$(cd "$(dirname "$0")/.." && pwd)"
case "$out" in /*) ;; *) out="$PWD/$out" ;; esac

case "$out" in
  *.aar)
    if [ -z "${ANDROID_NDK_HOME:-}" ]; then
      ANDROID_NDK_HOME="$(find "${ANDROID_HOME:?set ANDROID_HOME}/ndk" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n 1)"
    fi
    export ANDROID_NDK_HOME
    target=(-target=android/arm64,android/arm,android/amd64 -androidapi 29 -javapkg com.ensignenterprises.runner.tunnel) ;;
  *.xcframework)
    [ "$(uname -s)" = Darwin ] || { echo "This needs a Mac with Xcode." >&2; exit 2; }
    target=(-target=ios,iossimulator -iosversion 17.0) ;;
  *) echo "The output must end in .xcframework or .aar." >&2; exit 2 ;;
esac

cd "$root/server"
work="$root/out/tunnel"
mkdir -p "$work/bin" "$work/tmp" "$(dirname "$out")"
# gomobile runs gobind from the PATH, so both come from the versions in go.mod.
go build -o "$work/bin/" golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind
export PATH="$work/bin:$PATH" GOTMPDIR="$work/tmp" TMPDIR="$work/tmp"
# These leave out what tailcat doesn't use of Tailscale. Without the download,
# a computer that never built this doesn't know the folder.
go mod download github.com/tailscale/tailcat
tailcat="$(go list -m -f '{{.Dir}}' github.com/tailscale/tailcat)"
tags="$(tr -d '[:space:]' <"$tailcat/build-tags.txt"),ts_omit_ssh"
rm -rf "$out"
gomobile bind "${target[@]}" -tags "$tags" -trimpath -ldflags "-s -w -buildid=" -o "$out" ./phone
rm -f "${out%.aar}-sources.jar"
