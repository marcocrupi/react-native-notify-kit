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

The root `Package.swift` serves Notification Service Extensions only, as a manual setup next to a CocoaPods app target (see the README). Targets:

- `RNNotifeeCore` (the only product) — `packages/react-native/ios/RNNotifee/NotifeeExtensionHelper.m` only, depending on `NotifeeCore`; same module name as the pod, so `import RNNotifeeCore` works either way
- `NotifeeCore` (internal) — built straight from `ios/NotifeeCore/` (no copy step). Do not make it a product: the app target already gets the core from the `RNNotifee` pod, and each process must contain one core

The TurboModule (`RNNotifee`) is not in the package. React Native's SPM mode for the app target is not supported: React Native 0.88 and 0.89 do not autolink NotifyKit there and need `npx react-native spm scaffold`, which compiles the podspec sources (helper and core) in one target where `SWIFT_PACKAGE` is defined.

Never ship `Package.swift` or the SPM module maps in the npm package: React Native's SPM autolinker treats a `Package.swift` at the package root or in `ios/` as the library's own manifest. `packages/react-native/package.json` `files` excludes `ios/RNNotifeeCoreSPM`.

Each SPM module's public surface is a hand-written module map, kept outside the CocoaPods source folders so pods never pick it up:

- `ios/NotifeeCoreSPM/module.modulemap` — exposes `NotifeeCore.h` only
- `packages/react-native/ios/RNNotifeeCoreSPM/module.modulemap` — exposes `NotifeeExtensionHelper.h` only

When changing the core:

- A header that must be visible to SPM consumers has to be imported by `NotifeeCore.h` (or added to the module map)
- A new folder or non-source file under `ios/` must be listed in the `NotifeeCore` target's `exclude` in `Package.swift`
- `NotifeeExtensionHelper.m` imports the core with `@import NotifeeCore;` only when `NOTIFYKIT_SPM_NSE` is defined (by the `RNNotifeeCore` target) and with the relative `../NotifeeCore/NotifeeCore.h` otherwise; keep both branches. Do not switch on `SWIFT_PACKAGE`: React Native's scaffolded package defines it without a `NotifeeCore` module
- Xcode compiles package targets without `-fapplication-extension`, so app-only APIs in the core are not caught by the package build
- Verify with `bash scripts/test-ios-spm-nse.sh` (macOS: manifest, simulator and device builds, the scaffold shape, app extension API safety, Swift and Objective-C extension fixtures, Git tag resolution) and `yarn test:build-tooling`. The script reads the package scheme from `xcodebuild -list` (`NotifyKit` with Xcode 27)
- To check the documented setup in a real CocoaPods app, `scripts/lib/spm-nse-fixture.rb attach <App.xcodeproj> <ExtensionTarget> remote <git-url> <version>` links the `RNNotifeeCore` product to its existing extension target (run it with a Ruby that has the `xcodeproj` gem, after removing the extension's CocoaPods setup)

## Configuration

- **Deployment Target**: iOS 15.1+
- **Language**: Objective-C
- **Distribution**: Source files via CocoaPods (static framework); the Notification Service Extension product also via Swift Package Manager (`Package.swift`)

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
