# iOS Native Core (NotifeeCore)

Standalone iOS library providing notification functionality. Distributed as source files copied into the React Native package during build.

## Source Organization

All files in `NotifeeCore/`:

- `NotifeeCore.h/.m` — Main public interface (notification CRUD, permissions, categories)
- Categories extend `NotifeeCore` using `NotifeeCore+FrameworkName` pattern:
  - `+UNUserNotificationCenter` — UNUserNotificationCenterDelegate handling
  - `+NSNotificationCenter` — App lifecycle event observation (UIApplication notifications)
  - `+NSURLSession` — HTTP downloads for notification attachments
- `NotifeeCoreDelegateHolder` — Delegate pattern for event forwarding to consuming framework (React Native)
- `NotifeeCoreDownloadDelegate` — NSURLSession download delegate
- `NotifeeCoreExtensionHelper` — Notification Service Extension support (modify notifications before display)
- `NotifeeCoreUtil` — Utility functions

## Architecture

### Callback Blocks

All async operations use typed blocks:

```objc
typedef void (^notifeeMethodVoidBlock)(NSError *_Nullable);
typedef void (^notifeeMethodNSDictionaryBlock)(NSError *_Nullable, NSDictionary *_Nullable);
typedef void (^notifeeMethodNSArrayBlock)(NSError *_Nullable, NSArray *_Nullable);
```

### Delegate Holder

`NotifeeCoreDelegateHolder` forwards notification events from the core library to the consuming framework. The RN bridge registers as delegate to receive events and forward them to JavaScript.

## Build

```bash
# From repo root:
yarn build:core:ios     # Runs ./build_ios_core.sh
```

`build_ios_core.sh` is a simple copy: deletes `packages/react-native/ios/NotifeeCore/` and copies fresh sources from `ios/NotifeeCore/`.

### CocoaPods Configuration

Two podspecs consume this code (in `packages/react-native/`):

- `RNNotifee.podspec` — Main pod (includes NotifeeCore as subspec by default)
- `RNNotifeeCore.podspec` — Extension-only pod for Notification Service Extension targets

Podfile flags (set in consuming app's Podfile):

- `$NotifeeCoreFromSources=true` — Link directly to `ios/NotifeeCore/` sources (bypasses copy step, use for development)
- `$NotifeeExtension=true` — Use `RNNotifeeCore` pod for Notification Service Extension support

### Swift Package Manager

The root `Package.swift` exposes two products for Notification Service Extension targets. The TurboModule (`RNNotifee`) is not in it: apps get it from autolinking, as a pod or, in React Native 0.88+ SPM mode, from a `Package.swift` React Native generates out of `RNNotifee.podspec`. Keep `RNNotifee.podspec` evaluable by `pod ipc spec`, since that generator reads it.

Never ship this `Package.swift` inside the npm package (root or `ios/`): React Native's SPM autolinker would treat it as the library's own manifest and stop generating `RNNotifee`, so apps would lose the TurboModule.

- `NotifeeCore` — built straight from `ios/NotifeeCore/` (no copy step)
- `RNNotifeeCore` — `packages/react-native/ios/RNNotifee/NotifeeExtensionHelper.m` only, depending on `NotifeeCore`; same module name as the pod, so `import RNNotifeeCore` works either way

Each SPM module's public surface is a hand-written module map, kept outside the CocoaPods source folders so pods never pick it up:

- `ios/NotifeeCoreSPM/module.modulemap` — exposes `NotifeeCore.h` only
- `packages/react-native/ios/RNNotifeeCoreSPM/module.modulemap` — exposes `NotifeeExtensionHelper.h` only

When changing the core:

- A header that must be visible to SPM consumers has to be imported by `NotifeeCore.h` (or added to the module map)
- A new folder or non-source file under `ios/` must be listed in the `NotifeeCore` target's `exclude` in `Package.swift`
- `NotifeeExtensionHelper.m` imports the core with `@import NotifeeCore;` under `SWIFT_PACKAGE` and the relative `../NotifeeCore/NotifeeCore.h` otherwise; keep both branches
- Verify with `xcodebuild build -scheme NotifyKit-Package -destination 'generic/platform=iOS Simulator'` from the repo root

## Configuration

- **Deployment Target**: iOS 15.1+
- **Language**: Objective-C
- **Distribution**: Source files via CocoaPods (static framework); Notification Service Extension products also via Swift Package Manager (`Package.swift`)

## Code Style

MUST use **clang-format** with Google style:

```bash
yarn format:core:ios        # Format all .h/.m/.mm/.cpp files
yarn format:core:ios:check  # Check formatting (CI)
```

## Naming Conventions

- Classes: `Notifee` prefix (NotifeeCore, NotifeeCoreUtil)
- Constants: `kReactNativeNotifee` prefix for event names
- Enums: `NS_ENUM` with `NotifeeCore` prefix (NotifeeCoreEventType, NotifeeCoreNotificationType)
- Categories: `NotifeeCore+FrameworkName` pattern
