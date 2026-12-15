#!/usr/bin/env bash
# Compile the generated core and complete production TurboModule on Mac Catalyst.
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/verify-ios-core-generation.sh
build="$(mktemp -d "${TMPDIR:-/tmp}/notifykit-events.XXXXXX")"
trap 'rm -rf "$build"' EXIT
ios=packages/react-native/ios
sdk="$(xcrun --sdk macosx --show-sdk-path)"
frameworks="$sdk/System/iOSSupport/System/Library/Frameworks"

# Only the RN runtime boundary is replaced. Capture native resolve arguments
# before conversion to JS, and events after the real bridge chooses a channel.
mkdir "$build/NotifeeSpec" "$build/React"
cat > "$build/NotifeeSpec/NotifeeSpec.h" <<'STUB'
#include <memory>
typedef void (^RCTPromiseResolveBlock)(id);
typedef void (^RCTPromiseRejectBlock)(NSString *, NSString *, NSError *);
@protocol NativeNotifeeModuleSpec
- (void)getInitialNotification:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject;
@end
namespace facebook::react {
struct TurboModule {};
struct ObjCTurboModule { struct InitParams {}; };
struct NativeNotifeeModuleSpecJSI : TurboModule {
  explicit NativeNotifeeModuleSpecJSI(const ObjCTurboModule::InitParams &) {}
};
}
STUB
cat > "$build/React/RCTEventEmitter.h" <<'STUB'
#define RCT_EXPORT_MODULE()
@interface RCTEventEmitter : NSObject
- (void)startObserving;
- (void)stopObserving;
- (void)addListener:(NSString *)name;
- (void)removeListeners:(double)count;
- (void)sendEventWithName:(NSString *)name body:(id)body;
@end
STUB
echo '#define RCTRunningInAppExtension() NO' > "$build/React/RCTUtils.h"

flags=(-target "$(uname -m)-apple-ios15.1-macabi" -isysroot "$sdk" -I "$build"
       -I "$ios/NotifeeCore" -I "$ios/RNNotifee" -iframework "$frameworks" -F "$frameworks"
       -fobjc-arc -fblocks -Werror -Wno-implicit-const-int-float-conversion)
for file in "$ios"/NotifeeCore/*.m; do
  xcrun clang "${flags[@]}" -c "$file" -o "$build/$(basename "$file").o"
done
harness=NotifeeCoreEventsHarness
if [[ "${1:-}" == --badges ]]; then
  harness=NotifeeCoreBadgeHarness
  shift
fi
xcrun clang++ -std=c++17 "${flags[@]}" "$build"/*.o "$ios/RNNotifee/NotifeeApiModule.mm" \
  "ios/NotifeeCoreTests/$harness.mm" -framework UIKit -framework CoreGraphics \
  -framework Foundation -framework AVFoundation -framework ImageIO -framework UniformTypeIdentifiers -framework UserNotifications -framework Intents -o "$build/events"
"$build/events" "$@"
