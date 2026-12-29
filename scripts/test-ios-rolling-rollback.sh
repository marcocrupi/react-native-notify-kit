#!/usr/bin/env bash
# Mac Catalyst, production core with isolated notification center and defaults.
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(mktemp -d "${TMPDIR:-/tmp}/notifykit-rolling.XXXXXX")"
trap 'rm -rf "$build"' EXIT
core=ios/NotifeeCore
sdk="$(xcrun --sdk macosx --show-sdk-path)"
frameworks="$sdk/System/iOSSupport/System/Library/Frameworks"
xcrun --sdk macosx clang -target "$(uname -m)-apple-ios15.1-macabi" -isysroot "$sdk" \
  -iframework "$frameworks" -F "$frameworks" -I "$core" -fobjc-arc -Wall -Wextra -Werror \
  -Wno-unused-parameter -Wno-implicit-const-int-float-conversion \
  "$core"/*.m ios/NotifeeCoreTests/NotifeeCoreRollingRollbackHarness.m \
  -framework CoreGraphics -framework Foundation -framework Intents -framework UIKit \
  -framework AVFoundation -framework ImageIO -framework UniformTypeIdentifiers \
  -framework UserNotifications -o "$build/rolling"
TZ=UTC "$build/rolling" -AppleLocale en_US@calendar=gregorian
