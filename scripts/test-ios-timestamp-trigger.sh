#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/notifee-ios-timestamp-trigger.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
CORE="$REPO_ROOT/ios/NotifeeCore"
HARNESS="$REPO_ROOT/ios/NotifeeCoreTests/NotifeeCoreTimestampTriggerHarness.m"
BINARY="$BUILD_DIR/timestamp-trigger"
SIMULATOR="${1:-}"
ARCH="$(uname -m)"
FRAMEWORK_PATHS=()

# By default, use the Mac Catalyst host harness pattern. A booted iOS simulator
# UDID runs the same production sources and cases against the iOS runtime.
if [[ -n "$SIMULATOR" ]]; then
  SDK=iphonesimulator
  TARGET="$ARCH-apple-ios15.1-simulator"
  SDK_PATH="$(xcrun --sdk "$SDK" --show-sdk-path)"
else
  SDK=macosx
  TARGET="$ARCH-apple-ios15.1-macabi"
  SDK_PATH="$(xcrun --sdk "$SDK" --show-sdk-path)"
  IOS_FRAMEWORKS="$SDK_PATH/System/iOSSupport/System/Library/Frameworks"
  FRAMEWORK_PATHS=(-iframework "$IOS_FRAMEWORKS" -F "$IOS_FRAMEWORKS")
fi

printf 'BUILD sdk=%s version=%s target=%s\n' "$SDK" "$(xcrun --sdk "$SDK" --show-sdk-version)" "$TARGET"
# The full core has an existing unused callback parameter and a numeric conversion warning.
xcrun --sdk "$SDK" clang -fobjc-arc -Wall -Wextra -Werror \
  -Wno-unused-parameter -Wno-implicit-const-int-float-conversion \
  -target "$TARGET" -isysroot "$SDK_PATH" ${FRAMEWORK_PATHS[@]+"${FRAMEWORK_PATHS[@]}"} \
  -I "$CORE" "$CORE"/*.m "$HARNESS" \
  -framework CoreGraphics -framework Foundation -framework Intents \
  -framework UIKit -framework AVFoundation -framework ImageIO -framework UniformTypeIdentifiers -framework UserNotifications -o "$BINARY"

failed=0
run_case() {
  local zone="$1" calendar="$2" locale="$3" mode="$4" status=0
  shift 4
  printf 'CASE %s %s %s %s\n' "$mode" "$zone" "$calendar" "$*"
  if [[ -n "$SIMULATOR" ]]; then
    SIMCTL_CHILD_TZ="$zone" xcrun simctl spawn "$SIMULATOR" "$BINARY" \
      -AppleLocale "$locale" "$mode" "$zone" "$calendar" "$@" || status=$?
  else
    TZ="$zone" "$BINARY" -AppleLocale "$locale" "$mode" "$zone" "$calendar" "$@" || status=$?
  fi
  case "$status" in
    0) ;;
    1) failed=1 ;;
    *) exit "$status" ;;
  esac
}

gregorian=en_US@calendar=gregorian
buddhist=th_TH@calendar=buddhist
japanese=ja_JP@calendar=japanese
travel_archive="$BUILD_DIR/damascus.archive"
run_case Asia/Damascus gregorian "$gregorian" write "$travel_archive"
for zone in Asia/Damascus Asia/Beirut America/New_York Asia/Tokyo Asia/Dubai; do
  run_case "$zone" gregorian "$gregorian" read "$travel_archive"
done
run_case Asia/Damascus gregorian "$gregorian" travel "$travel_archive"

for source in gregorian buddhist japanese; do
  archive="$BUILD_DIR/$source.archive"
  run_case Asia/Tokyo "$source" "${!source}" write "$archive"
  for destination in gregorian buddhist japanese; do
    run_case Asia/Tokyo "$destination" "${!destination}" read "$archive"
  done
  run_case Asia/Tokyo "$source" "${!source}" native-write "$archive"
  run_case Asia/Kathmandu buddhist "$buddhist" native-read "$archive"
  run_case Pacific/Auckland japanese "$japanese" native-read "$archive"
done

run_case Europe/Rome gregorian "$gregorian" dst Africa/Algiers
run_case America/New_York gregorian "$gregorian" dst America/Lima
run_case Asia/Tokyo gregorian "$gregorian" anchors
exit "$failed"
