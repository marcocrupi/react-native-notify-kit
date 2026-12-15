#!/usr/bin/env bash
# Real Foundation networking and Apple media factories on Mac Catalyst.
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(mktemp -d "${TMPDIR:-/tmp}/notifykit-media.XXXXXX")"
trap 'rm -rf "$build"' EXIT
core=ios/NotifeeCore
sdk="$(xcrun --sdk macosx --show-sdk-path)"
frameworks="$sdk/System/iOSSupport/System/Library/Frameworks"
flags=(-target "$(uname -m)-apple-ios15.1-macabi" -isysroot "$sdk" -I "$core"
       -iframework "$frameworks" -F "$frameworks" -fobjc-arc -fblocks
       -Werror -Wno-implicit-const-int-float-conversion)
# Isolate the cache without replacing the downloader, file operations or builders.
xcrun --sdk macosx clang "${flags[@]}" -DNSSearchPathForDirectoriesInDomains=MediaCache \
  -c "$core/NotifeeCoreUtil.m" -o "$build/util.o"
sources=()
for file in "$core"/*.m; do
  if [[ "$file" != "$core/NotifeeCoreUtil.m" ]]; then sources+=("$file"); fi
done
xcrun --sdk macosx clang "${flags[@]}" "${sources[@]}" "$build/util.o" \
  ios/NotifeeCoreTests/NotifeeCoreHTTPMediaHarness.m -framework UIKit -framework CoreGraphics \
  -framework Foundation -framework AVFoundation -framework ImageIO -framework UniformTypeIdentifiers -framework UserNotifications -framework Intents -o "$build/media"
python3 scripts/lib/ios-http-media.py "$build" "$@"
