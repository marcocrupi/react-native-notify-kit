<!-- markdownlint-disable MD033 MD041 -->
<p align="center">
  <img src="https://raw.githubusercontent.com/marcocrupi/react-native-notify-kit/main/docs/assets/logo.png" alt="react-native-notify-kit" width="160" />
</p>

# react-native-notify-kit

Maintained Notifee-compatible fork: a feature-rich React Native notification library for Android, iOS, FCM Mode, and Expo CNG development builds.

<p align="center">
  <a href="https://www.npmjs.com/package/react-native-notify-kit"><img src="https://img.shields.io/npm/v/react-native-notify-kit.svg" alt="npm version"></a>
  <a href="https://www.npmjs.com/package/react-native-notify-kit"><img src="https://img.shields.io/npm/dw/react-native-notify-kit.svg" alt="Weekly npm downloads"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-blue.svg" alt="License"></a>
  <img src="https://img.shields.io/badge/platform-Android%20%7C%20iOS-green.svg" alt="Platform">
  <a href="https://docs.page/marcocrupi/react-native-notify-kit/react-native/environment-support"><img src="https://img.shields.io/badge/React%20Native-New%20Architecture-blue.svg" alt="React Native New Architecture required"></a>
  <a href="https://docs.page/marcocrupi/react-native-notify-kit/react-native/overview"><img src="https://img.shields.io/badge/docs-docs.page-blue.svg" alt="Documentation"></a>
  <a href="https://github.com/marcocrupi/react-native-notify-kit/actions/workflows/linting.yml"><img src="https://github.com/marcocrupi/react-native-notify-kit/actions/workflows/linting.yml/badge.svg?branch=main" alt="Code Quality Checks on main"></a>
</p>

<hr/>

> 📘 **Full documentation:** [docs.page/marcocrupi/react-native-notify-kit](https://docs.page/marcocrupi/react-native-notify-kit/react-native/overview) - public API reference, platform guides, FCM Mode, Expo CNG setup, server SDK, config plugin, and the `init-nse` CLI.

An actively maintained fork of Notifee for React Native notifications, continued and improved by Marco Crupi.

This repository preserves the original Notifee APIs and native core while continuing development for modern React Native releases.

## Why this fork

The original [Notifee](https://github.com/invertase/notifee) repository was **officially archived** by Invertase on April 7, 2026 (last release: v9.1.8, December 2024). The archived README recommends this fork (`react-native-notify-kit`) as a community-maintained drop-in replacement, alongside `expo-notifications`. Previously, in [issue #1254](https://github.com/invertase/notifee/issues/1254), the Invertase maintainer had already suggested migrating to `expo-notifications`.

However, `expo-notifications` does not cover several advanced capabilities that many production apps rely on:

- **Android foreground services** (ongoing notifications for background tasks)
- **Rich notification styles** (BigPicture, Messaging, Inbox)
- **Progress bar notifications**
- **Full-screen intent notifications** (alarm/call screens)
- **Ongoing / persistent notifications**

This fork fills the gap: it preserves all of Notifee's advanced features, migrates the bridge to React Native's **New Architecture** (TurboModules), and actively fixes the critical bugs left unresolved upstream. See the [bug fix table](#bugs-fixed-from-upstream-notifee) below. It also supports Expo CNG / prebuild development builds through an official config plugin. Expo Go is not supported.

## Project Status

<a href="https://github.com/marcocrupi/react-native-notify-kit/commits"><img src="https://img.shields.io/github/last-commit/marcocrupi/react-native-notify-kit.svg" alt="Last commit"></a>

- Officially recommended by Invertase as the community-maintained fork (April 2026)
- Maintained fork of Notifee — actively developed and published as `react-native-notify-kit`
- New Architecture only (TurboModules). The npm peer range admits React Native 0.73, which lacks the Android bridge superclass required by this package. See [environment support](https://docs.page/marcocrupi/react-native-notify-kit/react-native/environment-support) for template and toolchain limits.
- Expo CNG / prebuild support for development builds. Expo Go is not supported.
- iOS FCM Mode Notification Service Extension automation via config plugin.
- Android foreground service manifest configuration via config plugin, with explicit opt-in for foreground service types.
- Internal development baseline is React Native `0.85.3`. Maintenance prioritizes the latest stable React Native release.
- With published NotifyKit `10.10.2`, the latest build-verified React Native version is `0.88.1`, and the build-verified Expo SDKs are 57 and 58.
- Automated compatibility screening covers Android and iOS Debug builds. For exact versions, runtime limits and screening runs, see [Environment Support](https://docs.page/marcocrupi/react-native-notify-kit/react-native/environment-support) and the [GitHub Actions workflow](https://github.com/marcocrupi/react-native-notify-kit/actions/workflows/compatibility.yml).
- License: `Apache-2.0`
- Full changelog: [CHANGELOG.md](CHANGELOG.md)
- See the [security policy](https://github.com/marcocrupi/react-native-notify-kit/blob/main/SECURITY.md) for supported versions and private vulnerability reporting.
- See the [contribution guide](https://github.com/marcocrupi/react-native-notify-kit/blob/main/CONTRIBUTING.md) for filing issues, setting up the development environment, and running tests.

The native core (NotifeeCore) is compiled from source as part of the bridge module (since 9.2.0). The fork retains the original `@notifee/react-native` public API.

**10.12.0** adds opt-in native repeating triggers on iOS with [`iosSchedulingMode: 'native'`](https://docs.page/marcocrupi/react-native-notify-kit/react-native/triggers#choosing-an-ios-schedule) and makes rolling schedules more reliable when they are replaced, cancelled or refreshed. Existing schedules stay rolling. [Release notes](https://docs.page/marcocrupi/react-native-notify-kit/react-native/release-notes)

**10.11.0** adds Swift Package Manager support for iOS Notification Service Extensions and fixes issues with Expo prebuild, CocoaPods setup, badges and notification attachments. Existing nested bare extensions need a [manual Podfile migration](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode#migrate-an-existing-bare-cocoapods-extension). [Release notes](https://docs.page/marcocrupi/react-native-notify-kit/react-native/release-notes)

**10.10.3** updates development and smoke-test dependencies and adds React Native and Expo compatibility screening and documentation. [Release notes](https://docs.page/marcocrupi/react-native-notify-kit/react-native/release-notes)

**10.10.2 fixes iOS one-off timestamp triggers ([#97](https://github.com/marcocrupi/react-native-notify-kit/issues/97)).** One-off triggers created with 10.10.2 or later keep their intended delivery time across device time-zone and calendar changes. Reschedule pending one-off triggers created before 10.10.2 to apply the fix.

**10.10.1 iOS NSE and Android permission fixes — [#95](https://github.com/marcocrupi/react-native-notify-kit/issues/95), [#92](https://github.com/marcocrupi/react-native-notify-kit/issues/92):** Expo and bare CLI NSE generators now set `$NotifeeExtension = true` before autolinking so only `RNNotifeeCore` is compiled, incremental `expo prebuild` keeps React Native's `RCTNewArchEnabled` entry in the NSE `Info.plist`, iOS delegate forwarding contains duplicate-peer and synchronous delegate cycles, and Android `requestPermission()` starts on the main thread.

**10.10.0 Android permissions:** new `shouldShowRequestPermissionRationale()` query for Android's current recommendation to show explanatory UI before requesting notification permission. The result does not determine whether another permission dialog can appear.

**10.9.1 Android fixes — [#88](https://github.com/marcocrupi/react-native-notify-kit/issues/88):** `getInitialNotification()` no longer replays consumed identifiable interactions; new interactions, including taps reusing a notification ID, remain available. Supported recovery and native full-screen capture use the [documented one-shot and latest-wins semantics and limits](https://docs.page/marcocrupi/react-native-notify-kit/react-native/events#android-consumption-and-recovery). Related upstream [notifee#880](https://github.com/invertase/notifee/issues/880) is not claimed fully resolved by this qualification.

## Ecosystem Adoption

Mendix documents the replacement of `@notifee/react-native` with `react-native-notify-kit` in these native mobile releases.

- [Native Mobile Builder 1.0.147](https://docs.mendix.com/releasenotes/mobile/mendix-native-mobile-builder/#10147) (August 12, 2026) switched the local notifications library for Studio Pro 11 and later.
- Native Template [20.0.0](https://docs.mendix.com/releasenotes/mobile/nt-20-rn/#2000) (August 3, 2026), [19.1.3](https://docs.mendix.com/releasenotes/mobile/nt-19-rn/#1913) and [17.4.1](https://docs.mendix.com/releasenotes/mobile/nt-17-rn/#1741) (both August 7, 2026).
- Make It Native App [11.12.1](https://docs.mendix.com/releasenotes/mobile/make-it-native/#android-11121--ios-11121) and [11.6.7](https://docs.mendix.com/releasenotes/mobile/make-it-native/#android-1167--ios-1167) (both released August 12, 2026, for Android and iOS).

This documented third-party use implies no affiliation, sponsorship, or endorsement.

## Installation

```bash
yarn add react-native-notify-kit
# or
npm install react-native-notify-kit
```

For iOS, run `cd ios && pod install` after installing.

## Migration from @notifee/react-native

Check your app against [Environment Support](https://docs.page/marcocrupi/react-native-notify-kit/react-native/environment-support) before migrating from the original Notifee package.

1. **Swap the package:**

   ```bash
   yarn remove @notifee/react-native
   yarn add react-native-notify-kit
   ```

2. **Update imports** — find and replace across your codebase:

   ```diff
   - import notifee from '@notifee/react-native';
   + import notifee from 'react-native-notify-kit';
   ```

   The default export is still called `notifee`, so your application code stays the same — only the import path changes.

3. **Reinstall pods** (iOS):

   ```bash
   cd ios && pod install
   ```

## Quick Start

```ts
import notifee, { AndroidImportance } from 'react-native-notify-kit';

// 1. Request permission (required on Android 13+ and iOS)
await notifee.requestPermission();

// 2. Create a channel (Android only, required for Android 8+)
await notifee.createChannel({
  id: 'default',
  name: 'Default Channel',
  importance: AndroidImportance.HIGH,
});

// 3. Display a notification
await notifee.displayNotification({
  title: 'Hello',
  body: 'This is a local notification',
  android: { channelId: 'default' },
});
```

> **Note:** The default export name `notifee` is kept intentionally for backward compatibility. If you're migrating from `@notifee/react-native`, a simple find-and-replace of the import path is all you need.

### 4. Handle events

In your `index.js` (before `AppRegistry.registerComponent`):

```ts
import notifee from 'react-native-notify-kit';

// Background/killed state events
notifee.onBackgroundEvent(async ({ type, detail }) => {
  console.log('Background event:', type, detail.notification?.id);
});
```

In your React component:

```ts
import { useEffect } from 'react';
import notifee, { EventType } from 'react-native-notify-kit';

useEffect(() => {
  return notifee.onForegroundEvent(({ type, detail }) => {
    if (type === EventType.PRESS) {
      console.log('Notification pressed:', detail.notification?.id);
    }
  });
}, []);
```

> **Android event reliability:** Registering `onForegroundEvent()` initializes the native event relay. Pending events received while the `ReactContext` is unavailable are buffered. If the context becomes unavailable after a flush takes its buffer snapshot, undelivered events are requeued so a later native event relay flush can deliver them without duplication in the validated recovery path, while preserving FIFO, the 10-event capacity, and drop-oldest behavior. No application code changes or warm-up calls such as `getDisplayedNotifications()` are required; continue registering foreground and background handlers at the recommended points shown above. This hardens the Android event path investigated in [react-native-notify-kit#47](https://github.com/marcocrupi/react-native-notify-kit/issues/47) and relates to the event reliability and buffering problem tracked in [invertase/notifee#1279](https://github.com/invertase/notifee/issues/1279); the scenarios are not necessarily identical.

<!-- Keep these callouts separate. -->

> **Which handler fires when (iOS):**
>
> - Tap a notification while the app is **active in foreground** → `onForegroundEvent` receives `PRESS`.
> - In the 10.10.2 pilot with RN 0.88.1, a notification tap with the iOS app still running in the background produced a background `PRESS`. A tap that relaunched a process-dead app produced a foreground `PRESS`, and the expected cold background route failed. [Pilot results](https://docs.page/marcocrupi/react-native-notify-kit/react-native/environment-support#react-native-088-validation)
> - Each successful immediate `displayNotification()` emits one `DELIVERED`, even when you reuse an ID. The bridge sends it to `onForegroundEvent` when active and to `onBackgroundEvent` otherwise, including during inactive startup.
> - On iOS, `getInitialNotification()` returns the available interaction once and resolves to `null` when empty or already consumed. The separate `PRESS` event can arrive before or after the promise resolves.
>
> Register **both** handlers if you need to react to taps in every app state.

### Android notification numbers and launcher badges

For notifications displayed through `notifee.displayNotification()`, use `android.badgeCount` to associate a number with
an individual Android notification:

```ts
await notifee.createChannel({
  id: 'messages',
  name: 'Messages',
  badge: true,
});

await notifee.displayNotification({
  id: 'messages',
  title: 'New messages',
  body: 'You have 5 unread messages',
  android: {
    channelId: 'messages',
    badgeCount: 5,
  },
});
```

`android.badgeCount` belongs to that notification and maps conceptually to AndroidX
`NotificationCompat.Builder.setNumber(...)`. Display the notification again with the same `id` and a new `badgeCount`
to update or replace it. The notification number itself is not limited to API level 26.

On Android 8.0 (API level 26) and above, `badge: true` allows notifications in the channel to contribute to launcher
badging; it does not set a count. Launcher and OEM behavior determines whether a number, only a notification dot, or a
different aggregation is shown, so a numeric badge on the app icon is not guaranteed.

Unlike the global iOS `notifee.setBadgeCount()` API, Android has no equivalent standard public API independent of posted
notifications. `badgeCount: 0` neither cancels the posted notification nor provides a portable way to clear a global
Android badge. See [Android Appearance: Badges](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/appearance#badges)
for complete details.

## Notifee FCM Mode (NEW in 10.0.0, Expo CNG in 10.4.0)

**Use `react-native-notify-kit` as the sole FCM display layer on both Android and iOS** with data messages on Android and alert pushes on iOS. Ship a server SDK payload, let the client handle it in one line, and set up the iOS Notification Service Extension with the Expo config plugin or, for bare React Native, the `init-nse` CLI. On Android, FCM Mode remains data-only: RNFirebase receives the message and calls `notifee.handleFcmMessage`.

```bash
# server: build the payload
import { buildNotifyKitPayload } from 'react-native-notify-kit/server';
await admin.messaging().send(buildNotifyKitPayload({ token, notification: { title, body, android, ios } }));

# client (Android + iOS): one line in setBackgroundMessageHandler / onMessage
await notifee.handleFcmMessage(remoteMessage);

# iOS NSE setup for bare React Native
npx react-native-notify-kit init-nse && cd ios && pod install
```

Need to inspect or patch a reconstructed notification before display—for example, to apply your own Android BigPicture image? Use `notifee.buildFcmNotification(remoteMessage)`, modify the returned notification, then call `displayNotification()` yourself. Do not also call `handleFcmMessage` for that message. See the [FCM Mode guide](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode) for the complete build-only flow and iOS display-policy considerations.

### Expo CNG / development builds

Use a custom native development build for Expo CNG. Expo Go cannot load NotifyKit's native module. Base Debug builds passed for Expo 57.0.34 / RN 0.86.3 and Expo 58.1.1 / RN 0.88.1 with 10.10.2. [Expo build and smoke results](https://docs.page/marcocrupi/react-native-notify-kit/react-native/environment-support#expo-cng)

On iOS, add the config plugin to your Expo config and run prebuild; the plugin generates and wires the Notification Service Extension used by NotifyKit FCM Mode.

```ts
export default {
  expo: {
    name: 'MyApp',
    slug: 'my-app',
    ios: {
      bundleIdentifier: 'com.example.myapp',
    },
    plugins: [
      [
        'react-native-notify-kit',
        {
          ios: {
            notificationServiceExtension: true,
          },
        },
      ],
    ],
  },
};
```

On Android, FCM Mode stays data-only. Configure Firebase and RNFirebase in the app, create the Android channel used by your payloads, then call `notifee.handleFcmMessage(remoteMessage)` from RNFirebase `onMessage` and `setBackgroundMessageHandler`. The 10.4.0 Android device run used Expo SDK 55 and RN 0.83.6 and covered foreground and background delivery with the `android-expo-smoke` scenario.

#### Android notification small icons

For Expo CNG/prebuild projects, the config plugin can generate small notification icon resources without manually editing generated `android/` directories. This resource-generation option is independent of FCM Mode:

```ts
export default {
  expo: {
    plugins: [
      [
        'react-native-notify-kit',
        {
          android: {
            icons: [
              {
                name: 'notification_message',
                path: './assets/notification-message.png',
                type: 'small',
              },
              {
                name: 'notification_warning',
                path: './assets/notification-warning.png',
                type: 'small',
              },
            ],
          },
        },
      ],
    ],
  },
};
```

During prebuild, each entry generates density-specific PNG drawable resources (`mdpi` 24×24, `hdpi` 36×36, `xhdpi` 48×48, `xxhdpi` 72×72, and `xxxhdpi` 96×96) with a transparent background and `cover` resizing. The source `path` must be a project-relative PNG inside the project root. The `name` must start with a lowercase letter and contain only `a-z`, `0-9`, and `_`; invalid names are rejected rather than normalized. The array supports multiple icons and preserves their order. Each entry must include `type: 'small'`; omitting it or using another type fails during configuration/prebuild. The plugin also writes an Android resource-shrinker keep rule for the generated icons.

`android.icons` generates resources; it does not select an icon for a notification. Pass the configured resource `name`—not its file path—to `android.smallIcon`:

```ts
await notifee.displayNotification({
  title: 'New message',
  android: {
    channelId: 'messages',
    smallIcon: 'notification_message',
  },
});
```

This option does not configure Firebase or set `com.google.firebase.messaging.default_notification_icon`.

Android foreground service manifest configuration is also available through the NotifyKit config plugin, but it is explicit opt-in:

```ts
export default {
  expo: {
    plugins: [
      [
        'react-native-notify-kit',
        {
          android: {
            foregroundService: {
              types: ['shortService'],
            },
          },
        },
      ],
    ],
  },
};
```

The plugin does not configure Firebase, does not add `USE_EXACT_ALARM`, does not add `USE_FULL_SCREEN_INTENT`, and does not choose a foreground service type by default.

See the full guide: **[docs/fcm-mode.mdx](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode)** — covers architecture, server SDK reference, client API, NSE setup, payload schema, migration, troubleshooting, and known limitations.

## Push Notifications (Firebase)

This library handles notification **display and management**. For receiving push notifications, pair it with [`@react-native-firebase/messaging`](https://rnfirebase.io/messaging/usage):

Firebase setup remains the consumer app's responsibility. The NotifyKit Expo config plugin does not install or configure Firebase, does not copy `google-services.json`, and does not patch Gradle for Firebase.

> **New in 10.0.0:** for a turnkey FCM integration that handles both platforms (data-only on Android, APNs alerts on iOS), use **[Notifee FCM Mode](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode)** instead of the manual pattern below. The sections that follow still apply for basic Firebase setup (google-services plugin, permissions, APNs capability).

### Android setup

1. Add Firebase dependencies to your app:

   ```bash
   yarn add @react-native-firebase/app @react-native-firebase/messaging
   ```

2. Add the google-services plugin to `android/build.gradle`:

   ```gradle
   classpath("com.google.gms:google-services:4.4.2")
   ```

3. Apply the plugin in `android/app/build.gradle`:

   ```gradle
   apply plugin: "com.google.gms.google-services"
   ```

4. Download `google-services.json` from [Firebase Console](https://console.firebase.google.com/) and place it in `android/app/`.

5. Add `POST_NOTIFICATIONS` permission to `AndroidManifest.xml` (required for Android 13+):

   ```xml
   <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
   ```

### iOS setup

1. Download `GoogleService-Info.plist` from Firebase Console and add it to your Xcode project.

2. Enable **Push Notifications** capability in Xcode:
   - Select your target > **Signing & Capabilities** > **+ Capability** > **Push Notifications**

3. Enable **Background Modes** > **Remote notifications**:
   - Select your target > **Signing & Capabilities** > **+ Capability** > **Background Modes** > check **Remote notifications**

4. Configure APNs certificates or keys in Firebase Console > Project Settings > Cloud Messaging.

### Display a push notification

```ts
import messaging from '@react-native-firebase/messaging';
import notifee from 'react-native-notify-kit';

messaging().onMessage(async remoteMessage => {
  await notifee.displayNotification({
    title: remoteMessage.notification?.title,
    body: remoteMessage.notification?.body,
    android: { channelId: 'default' },
  });
});
```

## iOS Notification Service Extension

To modify push notification content before display (e.g., attach images), create a Notification Service Extension. FCM Mode supports two automated setup paths: Expo CNG uses the config plugin, while bare React Native uses the `init-nse` CLI.

### Expo CNG automated setup

Use this for Expo prebuild / development builds:

```ts
export default {
  expo: {
    name: 'MyApp',
    slug: 'my-app',
    ios: {
      bundleIdentifier: 'com.example.myapp',
    },
    plugins: [
      [
        'react-native-notify-kit',
        {
          ios: {
            notificationServiceExtension: true,
          },
        },
      ],
    ],
  },
};
```

Run Expo prebuild or an EAS development build after adding the plugin. The plugin adds the EAS `appExtensions` entry and generates the Swift service, `Info.plist`, entitlements, Xcode target, `.appex` embed phase, and Podfile target. Expo Go is not supported.

**Updating an existing iOS project.** Back up native customizations first. With Expo 57.0.34 use `npx expo prebuild -p ios --no-clean` to keep the current project. Check the flags in your installed CLI. Recreating the native directory discards local edits before plugins run. The plugin checks the Podfile with Ruby and refuses nested or ambiguous extensions. Follow the [manual Podfile migration](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode#migrate-an-existing-bare-cocoapods-extension) and keep your custom Swift service, entitlements and hooks. For a manually maintained extension, leave NSE generation disabled.

### Bare React Native automated setup

For a new bare CocoaPods extension, run this from your project root with `react-native-notify-kit` installed. `init-nse` requires an existing Podfile and Ruby with Ripper, even for `--dry-run`.

```bash
npx react-native-notify-kit init-nse
cd ios && pod install
```

For remote attachments, set `notification.ios.attachments[0].identifier` in the Server SDK. Rebuild the extension with the updated helper to preserve that name. Older extensions may assign a different identifier. For local notifications use `ios.attachments[].id`. Attachment metadata in JavaScript describes the request and does not confirm delivery.

The CLI creates a Swift extension (`NotifyKitNSE` by default) and wires its build dependency and PlugIns copy phase in Xcode. Open the workspace, verify signing and build the app. For Expo CNG, use the config plugin. Swift Package Manager has a separate [manual setup](#swift-package-manager-notification-service-extension).

In a bare CocoaPods project the app and extension are **separate top-level targets**. The extension declares `RNNotifeeCore` directly. With `$NotifeeExtension = true` before autolinking, the app receives the same core through `RNNotifee`. Each process needs one core and helper. Keep React Native in the app. `$NotifeeCoreFromSources` is a separate development configuration.

Global `use_frameworks!` applies to both targets, including the React Native template's conditional `USE_FRAMEWORKS` at each `pod install`. With no directive, both use static libraries. For a host-local directive, the CLI mirrors an unconditional literal mode (static or dynamic frameworks, including bare `use_frameworks!` for dynamic). Multiple hosts, `abstract_target`, ambiguous local linkage and conflicting or late flags require manual setup. See the [CLI reference](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode#cli-reference).

#### Existing bare CocoaPods extensions

Back up the iOS project, Podfile, lockfile and extension files. Work on a copy. If the NSE is nested, move its **whole block** outside the app, remove `inherit! :search_paths` and explicitly preserve any local linkage, settings, paths and dependencies it needs. Set `$NotifeeExtension = true` once before requires and autolinking. Preserve hooks, service code, plist, entitlements and the Xcode relationship. `--force` overwrites templates on supported setups and refuses nested targets. It cannot migrate them.

Run `pod install` and build the workspace in Debug and Release. Check the extension link includes `RNNotifeeCore` and the app contains one `PlugIns/NotifyKitNSE.appex`. Review the diff before adopting it. If verification fails, restore the backup and reinstall pods. See the [migration checklist](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode#migrate-an-existing-bare-cocoapods-extension).

### Manual setup

For bare React Native projects with non-standard iOS paths or heavily-customized Xcode configurations where automation cannot patch the project cleanly:

1. In Xcode: **File > New > Target > Notification Service Extension**
2. Add to your Podfile:

   ```ruby
   # Place after header comments, before requires and autolinking.
   $NotifeeExtension = true

   # Keep your existing global linkage and complete app block here.
   # After the app's closing end, at the top level:
   target 'YourNSETarget' do
     # Repeat the app's use_frameworks! mode here only if local to the app.
     pod 'RNNotifeeCore', :path => '../node_modules/react-native-notify-kit'
   end
   ```

3. Use `NotifeeExtensionHelper` in your `NotificationService.m`:

   ```objc
   #import "NotifeeExtensionHelper.h"

   - (void)didReceiveNotificationRequest:(UNNotificationRequest *)request
                      withContentHandler:(void (^)(UNNotificationContent *))contentHandler {
       self.contentHandler = contentHandler;
       self.bestAttemptContent = [request.content mutableCopy];
       [NotifeeExtensionHelper populateNotificationContent:request
                                               withContent:self.bestAttemptContent
                                        withContentHandler:contentHandler];
   }
   ```

4. Implement `serviceExtensionTimeWillExpire` as a safety net. Notification Service Extensions have a ~30-second time budget; if your notification includes a large image attachment and the download is slow, the extension may be terminated before the content handler is called. Deliver a best-effort notification in the expiration handler:

   ```objc
   - (void)serviceExtensionTimeWillExpire {
       // Deliver the notification with whatever content we have so far
       // (e.g., without the image attachment if the download didn't finish).
       self.contentHandler(self.bestAttemptContent);
   }
   ```

5. Run `cd ios && pod install`

### Swift Package Manager (Notification Service Extension)

Bare React Native apps can install the Notification Service Extension through Swift Package Manager instead of CocoaPods. This is a manual setup with limits:

- The app target keeps using CocoaPods. NotifyKit does not support React Native's Swift Package Manager mode for the app target. React Native 0.88 and 0.89 do not autolink NotifyKit in that mode: they need a manifest generated with `npx react-native spm scaffold`.
- `init-nse` and the Expo config plugin only create CocoaPods extensions.
- SwiftPM support starts with `10.11.0`. Match the installed npm version to the exact Git tag, such as `v10.11.0`. Tags through `v10.10.3` have no manifest. The npm package itself excludes the SwiftPM manifest and module maps.
- Each process must contain one NotifyKit core. The app gets it from the `RNNotifee` pod and the extension from the `RNNotifeeCore` package product. Never link `RNNotifeeCore` to the app target, and do not also install the `RNNotifeeCore` pod in the extension. Leave `$NotifeeExtension` unset: it makes CocoaPods build an `RNNotifeeCore` pod for the app, with the same module name as the package product.

To set it up:

1. The package requires Swift tools 5.9 (Xcode 15 or later) and iOS 15.1 or later. Follow any higher requirements of your React Native app.
2. In Xcode, choose **File > Add Package Dependencies…** and enter `https://github.com/marcocrupi/react-native-notify-kit`. Set the dependency rule to **Exact Version** with the installed version of `react-native-notify-kit` (see `node_modules/react-native-notify-kit/package.json`). Version `X.Y.Z` on npm is tag `vX.Y.Z`. Pin the same exact version in `package.json`, without `^` or `~`, so that an install cannot move the app to another version.
3. Add the `RNNotifeeCore` product to the extension target only.
4. Call the helper from the extension:

   ```swift
   import RNNotifeeCore

   NotifeeExtensionHelper.populateNotificationContent(
     request,
     with: bestAttemptContent,
     withContentHandler: contentHandler
   )
   ```

   In Objective-C, use `@import RNNotifeeCore;` instead of `#import "NotifeeExtensionHelper.h"`.

5. Commit the `Package.resolved` file that Xcode writes under `xcshareddata/swiftpm/` in your `.xcworkspace`.
6. When you upgrade `react-native-notify-kit`, set the same exact version in Xcode in the same change and run `pod install`. Otherwise the app and the extension compile different versions of the core.

To migrate an existing CocoaPods extension, such as one created by `init-nse`:

1. In the Podfile, remove `$NotifeeExtension = true` and the extension's `pod 'RNNotifeeCore'` line. Remove the extension's `target` block if it has no other pods.
2. Run `cd ios && pod install` and confirm that `RNNotifeeCore` no longer appears in `Podfile.lock`. If you removed the `target` block, also confirm in Xcode that the extension target no longer links a `Pods_` framework or `libPods-` library, uses a `Pods-` base configuration or runs `[CP]` build phases.
3. Follow the steps above. Keep the extension's service code: the Swift service from `init-nse` already imports `RNNotifeeCore`.

Keep `init-nse` and `--force` away from this manual SwiftPM setup. They can recreate CocoaPods wiring or overwrite the service. In Expo projects, the config plugin's `notificationServiceExtension` option adds the same CocoaPods extension on every `npx expo prebuild`, and a regenerated `ios/` directory (`npx expo prebuild --clean`, or an EAS build of a project that does not commit `ios/`) loses a package added in Xcode. Use the config plugin's CocoaPods extension with Expo.

## Server SDK

`react-native-notify-kit` ships a **zero-dependency server SDK** under the `/server` subpath for building Firebase Admin-compatible FCM messages that the client `handleFcmMessage` handler consumes. Firebase Admin serializes each message to the FCM HTTP v1 request format. The SDK runs in Node.js 22+ and Firebase Cloud Functions.

```ts
import { buildNotifyKitPayload } from 'react-native-notify-kit/server';
import * as admin from 'firebase-admin';

const message = buildNotifyKitPayload({
  token: '<device FCM token>',
  notification: {
    id: 'order-42',
    title: 'Your order is on the way',
    body: 'Tap to see live tracking',
    data: { orderId: '42' },
    android: { channelId: 'orders', smallIcon: 'ic_notification' },
    ios: { sound: 'default', interruptionLevel: 'timeSensitive' },
  },
  options: { androidPriority: 'high', ttl: 3600 },
});

await admin.messaging().send(message);
```

`options.ttl` is expressed in seconds. Pass the message directly to Firebase Admin without an adapter or a manual unit conversion.

Full reference: [docs/fcm-mode.mdx#server-sdk-reference](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode#server-sdk-reference) (types, validation rules, payload shape, FCM 4 KB limit).

## CLI Tools

The library ships a small CLI at `npx react-native-notify-kit`. Currently one command is available:

- `npx react-native-notify-kit init-nse` — scaffolds an iOS Notification Service Extension (Swift), patches the Podfile, and wires `.pbxproj`. See [iOS NSE setup](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode#ios-nse-setup) for options.

Expo CNG users should use the config plugin for NSE setup instead of the CLI.

The CLI is prepacked into the main package at publish time, so `npx react-native-notify-kit` works immediately after `yarn add react-native-notify-kit` — no separate install.

## Jest Testing

Mock the native module in your Jest setup file:

```js
// jest.setup.js
jest.mock('react-native-notify-kit', () => require('react-native-notify-kit/jest-mock'));
```

Add to your Jest config:

```js
setupFiles: ['<rootDir>/jest.setup.js'],
transformIgnorePatterns: [
  'node_modules/(?!(jest-)?react-native|@react-native|react-native-notify-kit)'
],
```

## What's Different from Notifee

This fork is a complete migration to React Native's **New Architecture**:

- **TurboModules only** — no legacy Bridge support (`NativeModules` replaced with `TurboModuleRegistry`)
- **Android bridge rewritten in Kotlin** (original was Java)
- **iOS bridge uses Objective-C++** with `NativeNotifeeModuleSpecJSI` TurboModule conformance
- **Single Android module** — the original Notifee shipped a pre-compiled AAR bundled inside the npm tarball under a frozen Maven coordinate; this fork compiles the core from source as part of the React Native bridge module on every consumer build. Eliminates the `FAIL_ON_PROJECT_REPOS` issue on RN 0.74+ and the Gradle cache staleness bug that could serve outdated bytecode after `yarn upgrade`.
- **Expo CNG development builds** — iOS FCM Mode NSE automation and Android foreground service manifest configuration are available through the config plugin.
- **Public API compatibility** — existing apps use the same APIs to create, retrieve, update, and cancel trigger notifications
- **38 upstream bugs fixed** — see [Bugs Fixed from Upstream Notifee](#bugs-fixed-from-upstream-notifee) below
- **Reliable trigger notifications** — AlarmManager is the default backend instead of WorkManager, with automatic fallback when exact alarm permission is not granted
- **Custom repeat intervals for timestamp triggers** — `TimestampTrigger.repeatInterval` supports recurrences such as every 2 days, every 2 weeks, or every 3 months from a selected start date. On iOS, the default rolling schedule supports these intervals and deferred starts.
- **Optional native repeats on iOS** — Set `iosSchedulingMode: 'native'` for an hourly, daily, or weekly reminder that starts at the next calendar match. iOS repeats one request in the original time zone without app top-ups. Existing schedules stay rolling. See [Choosing an iOS schedule](https://docs.page/marcocrupi/react-native-notify-kit/react-native/triggers#choosing-an-ios-schedule) for examples and restrictions.
- **New API: `setNotificationConfig()`** — opt-out flag to prevent Notifee from intercepting iOS remote notification handlers (see [New APIs](#new-apis) below)
- **Baseline Profile** — the library AAR ships a Baseline Profile that instructs ART to AOT-compile the foreground service notification hot path at install time, eliminating JIT penalty on first invocation

See [Environment Support](https://docs.page/marcocrupi/react-native-notify-kit/react-native/environment-support) for Android and iOS build requirements and the exact combinations evaluated. The [installation guide](https://docs.page/marcocrupi/react-native-notify-kit/react-native/installation) covers Android SDK configuration.

## Bugs Fixed from Upstream Notifee

This fork fixes the following bugs that were never resolved in the original Notifee repository:

| Bug                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | Platform | Upstream Issue                                                                                                                                                                  | Fixed in                                                                                                                                           |
| -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| Notifee intercepts iOS remote notification tap handlers, breaking RNFB `onNotificationOpenedApp` / `getInitialNotification`                                                                                                                                                                                                                                                                                                                                                                                          | iOS      | [#912](https://github.com/invertase/notifee/issues/912)                                                                                                                         | 9.1.12                                                                                                                                             |
| `completionHandler` not called on notification dismiss                                                                                                                                                                                                                                                                                                                                                                                                                                                               | iOS      | Pre-existing                                                                                                                                                                    | 9.1.12                                                                                                                                             |
| `completionHandler` not called in `willPresentNotification` fallback                                                                                                                                                                                                                                                                                                                                                                                                                                                 | iOS      | Pre-existing                                                                                                                                                                    | 9.1.12                                                                                                                                             |
| `getInitialNotification()` returns `null` on cold start (deprecated `UIApplicationLaunchOptionsLocalNotificationKey` check)                                                                                                                                                                                                                                                                                                                                                                                          | iOS      | [#1128](https://github.com/invertase/notifee/issues/1128)                                                                                                                       | 9.1.12                                                                                                                                             |
| `willPresentNotification:` fallback silently drops foreground notifications when no original delegate is captured (returns `None` instead of platform defaults)                                                                                                                                                                                                                                                                                                                                                      | iOS      | Pre-existing (introduced by partial fix in v9.1.12)                                                                                                                             | 9.1.20                                                                                                                                             |
| All delivered notifications dismissed from Notification Center when the app is opened                                                                                                                                                                                                                                                                                                                                                                                                                                | iOS      | [#828](https://github.com/invertase/notifee/issues/828)                                                                                                                         | 9.1.20                                                                                                                                             |
| `getInitialNotification()` returns `null` without `pressAction` configured                                                                                                                                                                                                                                                                                                                                                                                                                                           | Android  | [#1128](https://github.com/invertase/notifee/issues/1128)                                                                                                                       | 9.1.12                                                                                                                                             |
| Foreground press events silently dropped when React instance not ready                                                                                                                                                                                                                                                                                                                                                                                                                                               | Android  | [#1279](https://github.com/invertase/notifee/issues/1279)                                                                                                                       | 9.1.12                                                                                                                                             |
| Trigger notifications not firing on Android 14-15 when app is killed (missing `goAsync()` in `BroadcastReceiver`)                                                                                                                                                                                                                                                                                                                                                                                                    | Android  | [#1100](https://github.com/invertase/notifee/issues/1100)                                                                                                                       | 9.1.12                                                                                                                                             |
| `SCHEDULE_EXACT_ALARM` denial silently drops scheduled alarms (no fallback)                                                                                                                                                                                                                                                                                                                                                                                                                                          | Android  | [#1100](https://github.com/invertase/notifee/issues/1100)                                                                                                                       | 9.1.12                                                                                                                                             |
| `getNotificationSettings()` returns `DENIED` instead of `NOT_DETERMINED` on Android 13+ before permission requested                                                                                                                                                                                                                                                                                                                                                                                                  | Android  | [#1237](https://github.com/invertase/notifee/issues/1237)                                                                                                                       | 9.1.12                                                                                                                                             |
| Default `AlarmType.SET_EXACT` doesn't work in Doze mode; `AlarmType.SET` uses `RTC` instead of `RTC_WAKEUP`                                                                                                                                                                                                                                                                                                                                                                                                          | Android  | [#961](https://github.com/invertase/notifee/issues/961)                                                                                                                         | 9.1.12                                                                                                                                             |
| Foreground service crashes with ANR after ~3 min on Android 14+ (`shortService` timeout, missing `onTimeout()`)                                                                                                                                                                                                                                                                                                                                                                                                      | Android  | [#703](https://github.com/invertase/notifee/issues/703), [#1107](https://github.com/invertase/notifee/issues/1107)                                                              | 9.1.13                                                                                                                                             |
| Manifest merger failure when overriding `foregroundServiceType` on `ForegroundService`                                                                                                                                                                                                                                                                                                                                                                                                                               | Android  | [#1108](https://github.com/invertase/notifee/issues/1108)                                                                                                                       | 9.1.13                                                                                                                                             |
| Foreground service notifications dismissible on Android 13+ even with `ongoing: true` (library doesn't auto-set `ongoing` for foreground services)                                                                                                                                                                                                                                                                                                                                                                   | Android  | [#1248](https://github.com/invertase/notifee/issues/1248)                                                                                                                       | 9.1.14                                                                                                                                             |
| DST (daylight saving time) shifts repeating scheduled notifications by ±1 hour                                                                                                                                                                                                                                                                                                                                                                                                                                       | Android  | [#875](https://github.com/invertase/notifee/issues/875)                                                                                                                         | 9.1.14                                                                                                                                             |
| `!=` reference equality on String comparison in `NotificationPendingIntent` (latent — would activate when `getLaunchActivity()` returns a non-null value for `id=default`)                                                                                                                                                                                                                                                                                                                                           | Android  | Pre-existing (latent)                                                                                                                                                           | 9.1.19                                                                                                                                             |
| `pressAction.launchActivity` not defaulted at native layer when `pressAction.id === 'default'`                                                                                                                                                                                                                                                                                                                                                                                                                       | Android  | N/A (defense-in-depth)                                                                                                                                                          | 9.1.19                                                                                                                                             |
| Duplicate symbols linker error when using NSE (`$NotifeeExtension = true`) with static frameworks — `NotifeeExtensionHelper` compiled by both `RNNotifee` and `RNNotifeeCore` pods                                                                                                                                                                                                                                                                                                                                   | iOS      | Pre-existing                                                                                                                                                                    | 9.1.22                                                                                                                                             |
| `Could not resolve app.notifee:core:+` / `FAIL_ON_PROJECT_REPOS` rejection — library injected a Maven repository into the consumer's `rootProject.allprojects` block, which broke on (a) RN 0.74+ with `dependencyResolutionManagement`, (b) Expo SDK 53/54 where `extraMavenRepos` is not propagated to subprojects, and (c) Gradle 8 dependency locking with legacy XML parsers                                                                                                                                    | Android  | [#1079](https://github.com/invertase/notifee/issues/1079), [#1226](https://github.com/invertase/notifee/issues/1226), [#1262](https://github.com/invertase/notifee/issues/1262) | 9.2.0                                                                                                                                              |
| Stale Gradle cache could serve outdated AAR bytecode after `yarn upgrade` — same Maven coordinate reused across releases violated Gradle's coordinate-immutability assumption                                                                                                                                                                                                                                                                                                                                        | Android  | N/A (architectural)                                                                                                                                                             | 9.2.0                                                                                                                                              |
| `EventType.DELIVERED` not emitted for `displayNotification()` in foreground (only for trigger notifications) — `notifeeTrigger != nil` guard in `willPresentNotification:` suppressed the event, breaking iOS/Android symmetry                                                                                                                                                                                                                                                                                       | iOS      | Pre-existing                                                                                                                                                                    | 9.3.0                                                                                                                                              |
| Tapping a notification without explicit `pressAction` does nothing (app doesn't open) — `NotificationPendingIntent.createIntent()` creates a tap-less PendingIntent when `pressActionModelBundle` is null, especially visible on trigger notifications after app kill                                                                                                                                                                                                                                                | Android  | Pre-existing (latent), [#291](https://github.com/invertase/notifee/issues/291)                                                                                                  | 9.3.0                                                                                                                                              |
| Foreground service notifications delayed up to 10 seconds on Android 12+ — library never calls `setForegroundServiceBehavior(FOREGROUND_SERVICE_IMMEDIATE)`                                                                                                                                                                                                                                                                                                                                                          | Android  | [#272](https://github.com/invertase/notifee/issues/272), [#1242](https://github.com/invertase/notifee/issues/1242)                                                              | 9.4.0                                                                                                                                              |
| `didReceiveNotificationResponse:` completionHandler delayed by 15 seconds via `dispatch_after`, blocking subsequent notification taps and risking handler leaks if the app is suspended during the wait                                                                                                                                                                                                                                                                                                              | iOS      | Pre-existing (TODO since 2020)                                                                                                                                                  | 9.4.0                                                                                                                                              |
| `requestPermission:` silently swallows `NSError` from `requestAuthorizationWithOptions`, making MDM and parental-control authorization failures invisible to JS consumers                                                                                                                                                                                                                                                                                                                                            | iOS      | Pre-existing (TODO since day 1)                                                                                                                                                 | 9.4.0                                                                                                                                              |
| `contentByUpdatingWithProvider:` errors suppressed via `nil` error pointer in `displayNotification:` and `createTriggerNotification:` — communication notifications with malformed SiriKit intents silently fail with nil content                                                                                                                                                                                                                                                                                    | iOS      | Pre-existing                                                                                                                                                                    | 9.4.0                                                                                                                                              |
| `getBadgeCount:` completion block never called when running in an app extension, causing JS promises to hang forever in NSE handlers                                                                                                                                                                                                                                                                                                                                                                                 | iOS      | Pre-existing                                                                                                                                                                    | 9.4.0                                                                                                                                              |
| Notification Service Extension attachment downloads had no timeout cap (default 60-second `NSURLSession` timeout exceeds iOS's ~30-second NSE budget), causing extension process kill and notification loss on slow networks                                                                                                                                                                                                                                                                                         | iOS      | Pre-existing                                                                                                                                                                    | 9.4.0                                                                                                                                              |
| `cancelTriggerNotifications()` / `createTriggerNotification()` promises resolve before Room DB write completes, causing ~3% race on cancel-then-create patterns. Also fixes a previously-undocumented reboot-recovery data-loss bug in `NotifeeAlarmManager.rescheduleNotification` and an ordering bug in `NotificationManager.doScheduledWork`                                                                                                                                                                     | Android  | [#549](https://github.com/invertase/notifee/issues/549)                                                                                                                         | 9.5.0                                                                                                                                              |
| Scheduled trigger notifications silently lost across device reboot on OEM devices (Xiaomi MIUI, OnePlus, Huawei EMUI, Oppo ColorOS, Vivo FuntouchOS) whose vendor OS suppresses `BOOT_COMPLETED` until the user manually enables autostart. Also handles zombie non-repeating triggers whose fire time already passed (fire-once within a 24-hour grace period, then delete the Room row; delete silently beyond the grace period) and adds try/catch/finally guards to all notifee `BroadcastReceiver` async paths. | Android  | [#734](https://github.com/invertase/notifee/issues/734)                                                                                                                         | 9.6.0                                                                                                                                              |
| `RepeatFrequency.DAILY` / `WEEKLY` triggers fire on day 1 but never on day 2+ (also reproduces with arrays of 24 daily reminders) — pre-fix: stale Room anchors after the post-fire repeat recalculation, plus DST ±1h shift on repeating triggers, plus reboot recovery silently dropping the rearmed PendingIntent on OEM devices that suppress `BOOT_COMPLETED`                                                                                                                                                   | Android  | [#601](https://github.com/invertase/notifee/issues/601), [#1063](https://github.com/invertase/notifee/issues/1063)                                                              | 9.1.14 (DST + persist recalc) + 9.5.0 (await Room) + 9.6.0 (BOOT_COUNT cold-start, race guard)                                                     |
| Scheduled `TIMESTAMP` trigger notifications lost after device reboot on Android 14 emulator with battery optimizations off — pre-fix: `RebootBroadcastReceiver` dropped the goAsync handoff before Room writes completed; OEM devices that suppress `BOOT_COMPLETED` never re-armed the alarm at all                                                                                                                                                                                                                 | Android  | [#991](https://github.com/invertase/notifee/issues/991)                                                                                                                         | 9.1.12 (goAsync in `RebootBroadcastReceiver`) + 9.5.0 (await Room in `rescheduleNotification`) + 9.6.0 (BOOT_COUNT cold-start for OEM suppressors) |
| `ObjectAlreadyConsumedException` in headless task when the same `WritableMap` is reused or the `taskConfig` accessor is read twice — `TaskConfig.init` mutated the caller's map instead of copying it first. Latent in most apps but observed in production by upstream users with high-frequency headless events                                                                                                                                                                                                    | Android  | [#266](https://github.com/invertase/notifee/issues/266)                                                                                                                         | 9.6.0                                                                                                                                              |
| `getDisplayedNotifications()` returned no `data` field on Android, breaking iOS/Android API symmetry where iOS exposes custom keys via `parseDataFromUserInfo:` (see platform limitation note below — the fix is API parity for app-posted notifications, not a workaround for FCM background auto-display)                                                                                                                                                                                                          | Android  | [#393](https://github.com/invertase/notifee/issues/393)                                                                                                                         | 9.7.0                                                                                                                                              |
| Small icon resolution failure in release builds causes `IllegalArgumentException` at `NotificationCompat.Builder.build()` — library now falls back to the app launcher icon and logs a warning instead of failing the notification display                                                                                                                                                                                                                                                                           | Android  | [#733](https://github.com/invertase/notifee/issues/733)                                                                                                                         | 10.1.0                                                                                                                                             |
| Android 13+ `requestPermission()` can fail with `NullPointerException` in `View.dispatchCancelPendingInputEvents()` — `Activity.requestPermissions()` was started on the native modules thread instead of the UI thread                                                                                                                                                                                                                                                                                              | Android  | [#1064](https://github.com/invertase/notifee/issues/1064)                                                                                                                       | 10.10.1                                                                                                                                            |
| One-off `TimestampTrigger` notifications can fire early or late after the device changes time zone ([#97](https://github.com/marcocrupi/react-native-notify-kit/issues/97))                                                                                                                                                                                                                                                                                                                                          | iOS      | [#1033](https://github.com/invertase/notifee/issues/1033)                                                                                                                       | 10.10.2                                                                                                                                            |

> **Important note on `getDisplayedNotifications()` and FCM custom data on Android.**
>
> The 9.7.0 fix for [#393](https://github.com/invertase/notifee/issues/393) makes `getDisplayedNotifications()` expose a `data` field for notifications stored in `Notification.extras` (matching iOS shape). However, when the FCM Android SDK auto-displays a `notification`+`data` push while the app is in background or killed, custom `data` fields are placed only on the tap-action `PendingIntent` — never on `Notification.extras`. This is the FCM SDK's original design (see `CommonNotificationBuilder.createContentIntent` in [firebase-android-sdk](https://github.com/firebase/firebase-android-sdk/blob/master/firebase-messaging/src/main/java/com/google/firebase/messaging/CommonNotificationBuilder.java)) and is not workaroundable from any library — the PendingIntent's extras are sealed by Android's security model. Firebase tracks this gap in [firebase-android-sdk#2639](https://github.com/firebase/firebase-android-sdk/issues/2639) (open since 2021).
>
> **The fix does work** for these scenarios on Android: notifications created via `notifee.displayNotification({ data: {...} })`, FCM data-only messages handled in `onMessageReceived` followed by an explicit `displayNotification()` call, custom `FirebaseMessagingService.handleIntent` overrides that inject extras before display, and notifications from other libraries that call `NotificationCompat.Builder.addExtras(bundle)`.
>
> **Recommended pattern for full control over FCM push notifications on Android**: send FCM data-only messages (omit the `notification` field server-side), handle them in `onMessageReceived` (or a headless task in killed state), and render the notification yourself via `notifee.displayNotification()`. This gives full control over `data`, channel, styling, tap behavior, and is also Firebase's [official recommendation](https://firebase.blog/posts/2018/09/handle-fcm-messages-on-android/).
>
> **Reserved keys filtered from `data`** (custom payload keys matching these are dropped): prefixes `android.`, `google.`, `gcm.`, `fcm.` (with trailing dot — `fcmRegion`, `googleish` survive), `notifee` (no trailing dot — library's reserved namespace, `notifeeFoo` is also filtered), plus exact keys `from`, `collapse_key`, `message_type`, `message_id`, `aps`, `fcm_options`. The `fcm_options` exact-match matches iOS behavior on the Firebase analytics-label key. **Cross-platform note**: bare-`fcm` keys other than `fcm_options` (e.g. `fcmRegion`, `fcmToken`) are preserved on Android but filtered on iOS — rename server-side if you need strict parity.

<!-- Keep these callouts separate. -->

> **Note for policy-eligible apps requiring exact alarm APIs (alarm clocks, timers, calendars):**
> Add `<uses-permission android:name="android.permission.USE_EXACT_ALARM" />` to your app's
> `AndroidManifest.xml`. This permission is auto-granted and not revocable, but Google Play
> restricts its use to apps whose core function requires exact timing.
> For all other apps, the library uses `SCHEDULE_EXACT_ALARM` with automatic fallback
> to inexact alarms when the permission is not granted.

As bugs are fixed, this table is updated. See [CHANGELOG.md](CHANGELOG.md) for full details.

## Documented Workarounds for Platform Limitations

Some upstream Notifee issues are not bugs in the library itself but platform-level limitations imposed by Android's Doze mode and vendor power management — no library code can make `AlarmManager` deliver an alarm to, or a foreground service survive inside, an app the OEM has explicitly paused. For these, the fork provides **documented mitigations**: user-facing helper APIs, code-level self-healing where possible, and decision guides that steer consumers toward the Android primitive most resilient to the specific vendor policy.

| Upstream issue                                                           | Symptom                                                                                                                                                                                                                                                                                                                                                                                | Platform root cause                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | Fork mitigation                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| ------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [invertase/notifee#410](https://github.com/invertase/notifee/issues/410) | Foreground service paused on screen lock (Samsung OneUI, ~6 seconds after screen off on battery) and killed immediately when the app is backgrounded (Xiaomi MIUI)                                                                                                                                                                                                                     | Vendor aggressive battery-saver and autostart policies suspend or terminate foreground services of apps not whitelisted in the OEM's protected-apps / autostart settings. Partially Doze-related on non-exempt `foregroundServiceType` values; mostly OEM-specific behavior catalogued at [dontkillmyapp.com](https://dontkillmyapp.com/).                                                                                                                                                                                                                                                                                                            | **(1) Decision guide** — the [Timers: foreground service or `SET_ALARM_CLOCK`?](#timers-foreground-service-or-set_alarm_clock) section recommends the `SET_ALARM_CLOCK` trigger over a silent foreground service for rest, cooking, and recovery timer use cases. `setAlarmClock` is the same primitive the stock Clock app uses and is generally respected by vendor aggressive-kill policies. **(2) Foreground service use case matrix** — the [Foreground service use case guide](#foreground-service-use-case-guide) documents which `foregroundServiceType` values are Doze-CPU-exempt, which have type-specific timeouts, and the Google Play policy constraints that rule out misusing `mediaPlayback` for silent timers. **(3) `openPowerManagerSettings()` helper API** — points users toward known vendor autostart / protected-apps screen candidates when available; these links are best-effort because firmware variants may move, block, or remove those settings activities. |
| [invertase/notifee#734](https://github.com/invertase/notifee/issues/734) | Scheduled trigger notifications silently lost across a device reboot on OEM devices (Xiaomi MIUI, OnePlus, Huawei EMUI, Oppo ColorOS, Vivo FuntouchOS)                                                                                                                                                                                                                                 | The vendor OS suppresses the `BOOT_COMPLETED` broadcast to apps the user has not manually whitelisted, so the library's `RebootBroadcastReceiver` never runs and persisted `AlarmManager` triggers are never re-armed after reboot.                                                                                                                                                                                                                                                                                                                                                                                                                   | **(1) `BOOT_COUNT` cold-start self-heal (code)** — on every app init, `InitProvider` compares `Settings.Global.BOOT_COUNT` against the last-known value in `SharedPreferences` and re-arms every persisted trigger on a background thread if a boot delta is detected, even when `BOOT_COMPLETED` was never delivered. Paired with a process-wide `AtomicBoolean` race guard in `NotifeeAlarmManager.rescheduleNotifications` that prevents double-advancement when the reboot receiver and the cold-start path race. **(2) `openPowerManagerSettings()` helper API** — the same vendor-settings deep-link used by #410, pointing the user at the autostart whitelist for defense in depth.                                                                                                                                                                                                                                                                                                  |
| [invertase/notifee#927](https://github.com/invertase/notifee/issues/927) | Custom sound passed via `displayNotification({ android: { sound, channelId }, ios: { sound } })` is ignored for **remote push notifications** (FCM/APNs) delivered while the app is in background or killed — the system default sound plays instead. Foreground delivery and **locally-scheduled notifications** (`displayNotification`, `createTriggerNotification`) are unaffected. | When a remote push arrives while the app is killed, the JavaScript layer never runs — the system tray item is drawn by the OS (Android system + Firebase SDK; iOS + APNs) before any Notifee code executes. On Android API 26+, the `NotificationChannel` sound is set once at channel creation and is immutable thereafter — `NotificationCompat.Builder.setSound()` is silently ignored when the builder has a `channelId`. On iOS, the Notification Service Extension only rewrites incoming push content when the payload contains a `notifee_options` key (see `NotifeeCoreExtensionHelper.m:43`); a plain APNs payload is delivered unmodified. | **Documentation only — the platform contract cannot be worked around at the library layer.** Recipes by platform: **(Android)** create the `NotificationChannel` with the desired sound at first-run (the channel sound is immutable; to change it the channel must be deleted and recreated under a new `channelId`), and configure `AndroidNotification.sound` in the FCM payload server-side so the system tray honors it for background pushes. As a heavier alternative, switch the backend to an FCM data-only payload and call `displayNotification()` from a headless task — the JS-side `android.sound` is then honored, but this trades simplicity for the cost of running JS on every push. **(iOS)** either set `aps.sound` directly in the APNs payload, or install the Notification Service Extension (see `docs/react-native/ios/remote-notification-support.mdx`) and ship the sound under `notifee_options.ios.sound` in the push payload.                                  |

Both mitigations are intentionally additive to the existing reboot-recovery and foreground-service code paths and do not replace the consumer's responsibility to prompt the user for battery-optimization exemption when the use case warrants it. For a complete vendor-by-vendor reference of autostart, battery-saver, and background-restriction behavior, see [dontkillmyapp.com](https://dontkillmyapp.com/).

## Behavior changes from upstream

In addition to bug fixes, the fork makes a few opinionated default changes vs `@notifee/react-native` to improve reliability and reduce footguns. These are intentional behavioral differences that you should be aware of when migrating:

- **Trigger notifications use AlarmManager by default** instead of WorkManager (since 9.1.12). WorkManager is battery-friendly but unreliable for time-sensitive notifications — Android may defer or drop WorkManager tasks based on Doze mode and OEM power management. Opt out per-trigger with `alarmManager: false` in the trigger config if you need battery-friendly scheduling where exact timing is not critical.

- **`AlarmType` defaults to `SET_EXACT_AND_ALLOW_WHILE_IDLE`** (since 9.1.12) instead of upstream's `SET_EXACT`, for better Doze mode compatibility.

- **`ongoing` defaults to `true` when `asForegroundService: true`** (since 9.1.14), preventing foreground service notifications from being dismissed by the user on Android 13+. This matches pre-Android 13 platform behavior. Override by setting `ongoing: false` explicitly.

- **Foreground service notifications dismissed on Android 14+ are auto re-posted** (since 9.1.14) while the service is still running. Android 14 ignores `FLAG_ONGOING_EVENT` for most foreground service types (except `mediaPlayback`, `phoneCall`, and enterprise DPC); the library detects the dismissal and immediately re-displays the notification.

- **`pressAction.launchActivity` defaults to `'default'` at the native layer when `pressAction.id === 'default'`** (since 9.1.19). The TypeScript validator already applied this default since upstream PR #141 (Sept 2020), but native code paths bypassing the validator (e.g., trigger notifications restored from the Room database after reboot, headless tasks) could miss it. The fork closes the gap at the native layer as defense-in-depth — eliminates an entire class of "tap doesn't open app" bugs in Android task management edge cases.

- **`pressAction` defaults to `{ id: 'default', launchActivity: 'default' }` when omitted from the notification payload** (since 9.3.0). Upstream Notifee required an explicit `pressAction` for tap-to-open behavior — without it, the notification displayed but tapping did nothing (only the internal transparent `NotificationReceiverActivity` would launch and finish). The fork injects the default at both the TypeScript validator layer and the native `NotificationManager` layer (defense-in-depth for code paths bypassing the validator, such as trigger notifications rehydrated from Room DB after app kill). Opt out with `pressAction: null` for intentionally non-tappable notifications.

- **Library no longer hardcodes `foregroundServiceType` in its manifest** (since 9.1.13 — **BREAKING vs upstream**). Apps using `asForegroundService: true` on Android 14+ must declare their own `foregroundServiceType` on `app.notifee.core.ForegroundService` in their app manifest. See [Foreground Service Setup](#foreground-service-setup-android-14) below for migration instructions. Upstream hardcoded `shortService`, which caused a manifest merger failure ([#1108](https://github.com/invertase/notifee/issues/1108)) and a 3-minute timeout ANR crash ([#703](https://github.com/invertase/notifee/issues/703)).

- **Foreground service notifications use `FOREGROUND_SERVICE_IMMEDIATE` by default** (since 9.4.0 — **BREAKING vs upstream**). Upstream Notifee never called `setForegroundServiceBehavior()`, causing Android 12+ to defer foreground service notification display by up to 10 seconds unless the notification qualified for a system exemption. The fork now sets `FOREGROUND_SERVICE_IMMEDIATE` by default when `asForegroundService: true`, eliminating the delay. Opt out per-notification with `foregroundServiceBehavior: AndroidForegroundServiceBehavior.DEFERRED`. Additionally, the library now pre-loads critical foreground service classes and Binder proxies on a background thread during app startup (`InitProvider.onCreate`), reducing first-display cold-start latency by ~50–100 ms. Opt out of the warmup via `<meta-data android:name="notifee_init_warmup_enabled" android:value="false" />` in your app's `AndroidManifest.xml`.

- **iOS foreground `EventType.DELIVERED`** (since 9.3.0 — **BREAKING vs upstream**). Listeners that only expect scheduled notifications should also handle immediate displays. Each successful immediate request emits once. The presentation delegate still emits for foreground triggers and NotifyKit pushes. Triggers that fire while the app is in the background or closed do not emit `DELIVERED` on iOS. Use `getDisplayedNotifications()` to check what remains on return to the foreground.

- **Failed `smallIcon` resolution falls back to the app launcher icon instead of failing the notification** (since 10.1.0). Previously, when the string in `android.smallIcon` did not resolve to a valid resource ID at runtime (asset only in `src/debug/res/`, R8 resource shrinking, naming mismatch), the library logged the failure at DEBUG level — invisible in release logcat — and skipped `setSmallIcon()`, causing `NotificationCompat.Builder.build()` to throw `IllegalArgumentException`. The library now resolves to the app's launcher icon as a fallback and logs a warning with the original icon name and likely causes. See the [Troubleshooting section](#small-icon-not-showing-in-android-release-builds-falls-back-to-launcher-icon) for diagnosis tips.

These changes are documented in the [CHANGELOG](CHANGELOG.md) under the release that introduced them. If you rely on any of the upstream defaults, you can either pin to the specific behavior via the opt-out flags listed above, or open an issue to discuss.

## Foreground Service Setup (Android 14+)

**10.8.1 — [Issue #81](https://github.com/marcocrupi/react-native-notify-kit/issues/81):** on Android 12+, the library automatically handles a denied initial foreground promotion non-fatally for an eligible START retried or redelivered by Android after process death. Outside the qualified API 35+ tracked initial denial recovery described below for #82, app-requested START failures retain their existing error handling. This does not guarantee service survival or restart under Android/OEM restrictions. See the [Foreground Service guide](https://github.com/marcocrupi/react-native-notify-kit/blob/main/docs/react-native/android/foreground-service.mdx) for details.

Android 14 (API 34) requires all foreground services to declare an explicit `foregroundServiceType`. If you use `asForegroundService: true` in your notifications, add the following to your app's `AndroidManifest.xml`:

1. **Add the required permissions:**

   ```xml
   <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
   ```

   Some foreground service types require a matching `FOREGROUND_SERVICE_*` permission. `shortService` does not use a
   dedicated `FOREGROUND_SERVICE_SHORT_SERVICE` permission; keep `FOREGROUND_SERVICE`, declare the service type that
   matches your use case, and add any real type-specific permissions required by the Android platform.

2. **Declare the service type on Notifee's ForegroundService:**

   ```xml
   <application ...>
     <service
       android:name="app.notifee.core.ForegroundService"
       android:exported="false"
       android:foregroundServiceType="shortService" />
   </application>
   ```

Available types: `camera`, `connectedDevice`, `dataSync`, `health`, `location`, `mediaPlayback`, `mediaProjection`, `microphone`, `phoneCall`, `remoteMessaging`, `shortService`, `specialUse`, `systemExempted`. Choose the type that matches your use case — using the wrong type may cause Google Play policy violations.

> **Note:** `shortService` has a 3-minute timeout on Android 14+. Choose a type that matches the actual work and its permitted duration. Timeout handling prioritizes demotion when the callback executes, but timely teardown and JavaScript delivery remain best-effort under Android/OEM restrictions. See the [Foreground Service guide](docs/react-native/android/foreground-service.mdx#handling-fg_timeout).

### Foreground service use case guide

Choosing the right `foregroundServiceType` matters — the wrong choice can cause Doze-driven CPU suspension with the screen off, Google Play policy rejection, or premature kills by the Android 14+ type-specific timeouts. This matrix maps common use cases to the recommended type and calls out the caveats you need to know before shipping:

| Use case                                     | Recommended type                                   | Doze CPU exempt? | Type timeout                                          | Key caveat                                                                                                                        |
| -------------------------------------------- | -------------------------------------------------- | ---------------- | ----------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| Silent rest / workout / cooking timer        | **`SET_ALARM_CLOCK` trigger — not an FGS**         | N/A              | N/A                                                   | See the ["Timers: foreground service or `SET_ALARM_CLOCK`?"](#timers-foreground-service-or-set_alarm_clock) decision guide below. |
| Timer with audio cue (metronome, guided set) | `mediaPlayback`                                    | Yes              | None                                                  | Must actually play audio — silent `mediaPlayback` is a Play Store policy violation.                                               |
| Short operation (< 3 min)                    | `shortService`                                     | No               | **3 min**                                             | Native timeout handling and `EventType.FG_TIMEOUT` delivery are best-effort.                                                      |
| Long-running data sync                       | `dataSync`                                         | No               | 6 h cumulative per app/type per 24 h (target API 35+) | Coordinate the shared budget; OEM battery settings do not guarantee execution.                                                    |
| Location / navigation / fitness GPS          | `location`                                         | Yes              | None                                                  | Requires `ACCESS_FINE_LOCATION` runtime permission.                                                                               |
| Music / podcast / audiobook playback         | `mediaPlayback`                                    | Yes              | None                                                  | Must be real playback — see policy callout below.                                                                                 |
| Bluetooth / USB device sync                  | `connectedDevice`                                  | No               | None                                                  | Requires companion-device or Bluetooth permission.                                                                                |
| Enterprise / DPC / system-critical           | `specialUse` or `systemExempted`                   | Varies           | None                                                  | `specialUse` requires a `<property>` element and Play Store justification review.                                                 |
| Arbitrary deferrable background work         | **None — use `WorkManager` directly, not an FGS.** | N/A              | N/A                                                   | FGS is not the right abstraction for deferrable work.                                                                             |

> **Warning:** **`mediaPlayback` requires active audio playback.** [Google Play's Foreground Service Types policy](https://support.google.com/googleplay/android-developer/answer/13392821) explicitly prohibits declaring `mediaPlayback` for services that do not play audio. A silent timer, stopwatch, or rest-timer declared as `mediaPlayback` will be rejected during Play Store review. For silent long-running timers, prefer the `SET_ALARM_CLOCK` trigger path (see the decision guide below).

### Android 15+ additional FGS restrictions

Android 15 (API 35) tightens foreground service restrictions further:

- **`dataSync` cumulative 6-hour budget per app/type in a 24-hour window**, for apps targeting API 35+. A new START or process recreation does not reset it; bringing the app to the foreground resets the allowance under Android's rules. There is no reliable public API for the remaining budget.
- **`mediaProcessing` is a new dedicated type** for short media transcode / processing operations, with its own timeout.
- **`specialUse` requires a `<property>` element** on the `<service>` tag with `android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"` and a user-visible justification string. Play Store review uses this property to evaluate the declaration.
- **Timeout handling is hardened when the callback can execute.** Native handling prioritizes foreground demotion and coordinates conditional stopping with concurrent STARTs. `EventType.FG_TIMEOUT = 9` is Android-only and delivered best-effort, with optional `startId` and `fgsType`; it does not confirm Android service teardown, cancel JavaScript work, or authorize a restart. Device-level process suspension may still prevent timely handling.
- **Qualified initial promotion denial on API 35+ is non-fatal.** If Android denies `startForeground()` for an eligible tracked START on a never-promoted instance, the library terminalizes only that request, preserves other pending STARTs, and does not start its runner. This is separate from framework RETRY/REDELIVERY recovery after process death ([#81](https://github.com/marcocrupi/react-native-notify-kit/issues/81)).

See the [Foreground Service guide](docs/react-native/android/foreground-service.mdx#android-15-data-sync-timeouts) for timeout handling, interruptible tasks, and the limits of [Issue #82](https://github.com/marcocrupi/react-native-notify-kit/issues/82).

**10.9.0: optional best-effort run limit.** Set `android.foregroundServiceBestEffortStopAfterMs` to request a voluntary
stop attempt for a single `dataSync` foreground run on Android API 35+. It is disabled by default and accepts safe integer
milliseconds from 60,000 to 18,000,000, starting at the first successful promotion. Same-ID updates do not extend it.
The internal inexact AlarmManager alarm may arrive minutes late or never; this is not a hard maximum, does not cancel
JavaScript work, and has not been shown to eliminate vivo/iQOO/OEM timeout crashes. Native handling uses REMOVE and
selective stopping; the separate best-effort `FG_RUN_LIMIT_REACHED = 10` event does not certify AMS teardown.
A resolved `displayNotification()` Promise does not confirm alarm scheduling. See the
[complete contract, failure diagnostics and copyable example](docs/react-native/android/foreground-service.mdx#voluntary-best-effort-run-limit-api-35)
for validation, process-recreation limits and cooperative cancellation.

If you target API 35+, audit your `foregroundServiceType` choice against the matrix above before shipping. The canonical reference is the [Android 15 foreground service behavior changes](https://developer.android.com/about/versions/15/behavior-changes-15#fgs-changes) documentation.

### OEM Background Restrictions

Some Android vendors (Xiaomi/Redmi MIUI, Huawei/Honor EMUI, Oppo/Realme ColorOS, Vivo/iQOO FuntouchOS and OriginOS, Samsung OneUI) apply aggressive autostart and battery-saver restrictions that affect **both scheduled trigger notifications and running foreground services**:

- **Trigger notifications** — the vendor OS suppresses the `BOOT_COMPLETED` broadcast to apps the user has not explicitly whitelisted, so `AlarmManager`-backed triggers never re-arm after a device reboot until the user opens the app.
- **Foreground services** — the same vendor policy pauses or terminates a running foreground service as soon as the app is backgrounded. Symptoms reported in [invertase/notifee#410](https://github.com/invertase/notifee/issues/410) include the service pausing after ~6 seconds with the screen off on Samsung OneUI on battery, and immediate kill on Xiaomi MIUI when the app moves to the background.

This is platform-level behavior imposed by the vendor — no library can make `AlarmManager` deliver an alarm to, or a foreground service survive inside, an app the OEM has explicitly paused.

The fork mitigates this with two layers that work together:

**1. Automatic cold-start recovery.** On every app init, the library compares `Settings.Global.BOOT_COUNT` against the value recorded on the previous run. If a reboot has occurred since the last run — whether or not `BOOT_COMPLETED` was delivered to your app — the library re-arms every persisted trigger on a background thread. This means that on an OEM device where `BOOT_COMPLETED` was suppressed, simply opening your app (or having it cold-started by any other entry point: push notification, geofence, share intent) recovers all missed and upcoming alarms. Previously, opening the app alone did not recover them. This recovery runs unconditionally — it is not gated by the `notifee_init_warmup_enabled` metadata flag, because it is a correctness fix rather than a startup optimization.

**2. Vendor settings helper APIs.** The existing `getPowerManagerInfo()` and `openPowerManagerSettings()` APIs let your app guide the user toward known vendor settings candidates (Xiaomi Autostart, Huawei Protected Apps, Oppo Startup Manager, and 13 more vendors) to whitelist the app. These candidates are opened best-effort: Android may reject or fail to resolve a vendor-specific settings activity on some firmware variants, and the helper fails safely instead of crashing. Consumer apps do not need to inherit package-visibility `<queries>` declarations for these helpers, and the helper does not use the direct `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` request path. Whitelisting the app in vendor settings can restore normal reboot delivery and reduce background foreground-service kills on affected devices, but this remains subject to OEM firmware and user/device policy — so this helper is a mitigation path for **both** trigger-notification reliability and foreground-service reliability on OEM devices.

A typical integration that combines both layers looks like this:

```typescript
import notifee from 'react-native-notify-kit';
import { Alert, Platform } from 'react-native';

if (Platform.OS === 'android') {
  const info = await notifee.getPowerManagerInfo();
  if (info.activity) {
    // The user is on a device with a known vendor autostart activity.
    // Prompt them once (e.g. on first run, or after a scheduled notification
    // fails to fire on time), explaining why exact timing depends on this
    // permission.
    Alert.alert(
      'Allow background activity',
      'Your device restricts background apps by default. To reliably receive scheduled notifications, please enable autostart for this app.',
      [
        { text: 'Open settings', onPress: () => notifee.openPowerManagerSettings() },
        { text: 'Later', style: 'cancel' },
      ],
    );
  }
}
```

For the authoritative vendor-by-vendor matrix of autostart, battery optimization, and background-restriction behavior, see [dontkillmyapp.com](https://dontkillmyapp.com/).

> **Scope note:** the cold-start recovery path is best-effort. It runs as soon as Android invokes `InitProvider.onCreate` (before `Application.onCreate`), but may still be delayed by minutes or hours on a device where the user never opens your app after a reboot. For use cases that require guaranteed sub-second timing (alarm clocks, time-sensitive reminders, calendar events), also declare `USE_EXACT_ALARM` in your manifest (see the [note above](#bugs-fixed-from-upstream-notifee)) and prompt the user to whitelist your app via the vendor settings helper.
>
> **Defense in depth:** the cold-start `BOOT_COUNT` path and the traditional `RebootBroadcastReceiver` path both funnel into the same `NotifeeAlarmManager.rescheduleNotifications` entry point, which is guarded by a process-wide `AtomicBoolean` — whichever path runs first wins the reschedule cycle, and the second logs `Reschedule already in progress, skipping duplicate request` and exits cleanly. On real devices the two paths often _both_ fire, for a subtle reason observed during Step 6 smoke testing: when the system force-stops your app (during an install, crash recovery, or a `pm clear` from a QA tool) and then Android re-delivers `BOOT_COMPLETED` as soon as the package is launched again, the reboot receiver runs at the same time as `InitProvider.onCreate`'s cold-start check. You get both paths for free — proof of the race guard's design. On an OEM device that suppresses `BOOT_COMPLETED` outright, only the cold-start path runs. Either way the zombie re-fire loop is broken.

### Trigger Notification Reliability

This fork defaults to AlarmManager for trigger notifications on Android, instead of WorkManager.
This ensures scheduled notifications are delivered reliably even when the app is killed.

The original Notifee used WorkManager by default, which is battery-friendly but unreliable
for time-sensitive notifications — Android may defer or drop WorkManager tasks based on
battery optimization, Doze mode, and OEM power management.

This path also handles normal reboot recovery. Android clears `AlarmManager` registrations
during reboot, but NotifyKit persists local trigger notifications and re-arms them after boot.
Future one-shot `TriggerType.TIMESTAMP` triggers are supported by this recovery path; a trigger
does not need to be recurring or daily only to survive reboot, and push notifications are not
required for local scheduled trigger recovery. If exact-alarm access is missing, NotifyKit falls
back to an inexact alarm so the trigger is retained, but exact fire timing is not guaranteed.

If you need battery-friendly scheduling where exact timing is not critical (e.g., daily digest
notifications), you can opt out:

```typescript
await notifee.createTriggerNotification(notification, {
  type: TriggerType.TIMESTAMP,
  timestamp: Date.now() + 60000,
  alarmManager: false, // Uses WorkManager instead
});
```

#### AlarmType guide

When `alarmManager` is enabled (the default), the `alarmManager.type` field selects which
`android.app.AlarmManager` primitive is used to schedule the trigger. This fork supports all
five `AlarmType` values — including `SET_ALARM_CLOCK`, which upstream Notifee tracked in
[invertase/notifee#655](https://github.com/invertase/notifee/issues/655) and merged via
[#749](https://github.com/invertase/notifee/pull/749).

| AlarmType                        | Exact? | Wakes device? | Doze bypass? | Status bar icon | When to use                                                                    |
| -------------------------------- | ------ | ------------- | ------------ | --------------- | ------------------------------------------------------------------------------ |
| `SET`                            | No     | Yes           | No           | No              | Non-critical reminders that can slip by several minutes (daily digest).        |
| `SET_AND_ALLOW_WHILE_IDLE`       | No     | Yes           | Yes          | No              | Non-critical reminders that must still fire while the device is in Doze.       |
| `SET_EXACT`                      | Yes    | Yes           | No           | No              | Time-sensitive reminders when the app is reasonably sure not to be in Doze.    |
| `SET_EXACT_AND_ALLOW_WHILE_IDLE` | Yes    | Yes           | Yes          | No              | **Fork default.** Time-sensitive reminders that must fire even in Doze.        |
| `SET_ALARM_CLOCK`                | Yes    | Yes           | Yes          | **Yes**         | True alarm-clock / recovery-timer use cases — highest priority, OEM-resilient. |

`SET_ALARM_CLOCK` is the strongest Android guarantee available for a scheduled notification:

- **Status-bar alarm-clock icon.** The system renders the alarm-clock glyph in the status bar
  until the trigger fires, signalling to the user that an alarm is pending.
- **Least susceptible to OEM power management.** Vendor aggressive-kill policies (Xiaomi MIUI,
  Oppo ColorOS, Huawei EMUI, Vivo FuntouchOS — documented in the "OEM Background Restrictions"
  section and on [dontkillmyapp.com](https://dontkillmyapp.com/)) generally respect
  `setAlarmClock` even when they would otherwise drop `setExactAndAllowWhileIdle`. This is the
  same mechanism the stock Clock app uses.
- **Intended for the same reliability problem as [invertase/notifee#734](https://github.com/invertase/notifee/issues/734).**
  If your use case is a time-sensitive reminder, a rest-timer between gym sets, a cooking timer,
  or any recovery-timer scenario where a missed notification is user-visible damage, prefer
  `SET_ALARM_CLOCK` over the fork default.

```typescript
import notifee, { AlarmType, TriggerType } from 'react-native-notify-kit';

await notifee.createTriggerNotification(
  {
    title: 'Rest complete',
    body: 'Next set is ready.',
    android: { channelId: 'timers' },
  },
  {
    type: TriggerType.TIMESTAMP,
    timestamp: Date.now() + 90_000,
    alarmManager: {
      type: AlarmType.SET_ALARM_CLOCK,
    },
  },
);
```

**Exact-alarm permission on Android 12+.** `SET_EXACT`, `SET_EXACT_AND_ALLOW_WHILE_IDLE`,
and `SET_ALARM_CLOCK` all require exact-alarm access through `SCHEDULE_EXACT_ALARM` or
`USE_EXACT_ALARM`. This affects exact fire timing, not trigger persistence. If permission is
not granted, Notifee falls back to `setAndAllowWhileIdle` (inexact) instead of crashing or
dropping the trigger. Apps that require exact timing should check
`getNotificationSettings().android.alarm`, explain the permission, and guide users with
`openAlarmPermissionSettings()`. `SET_ALARM_CLOCK` can be considered for alarm-clock or
timer-like use cases within Android and Google Play policy constraints.

### Timers: foreground service or `SET_ALARM_CLOCK`?

A common question for this fork: **should a rest / cooking / recovery timer be a foreground service, or a scheduled trigger notification?** For most timer use cases the answer is the trigger path — and specifically `SET_ALARM_CLOCK`.

| Timer characteristic                                                    | Recommended approach                                                       |
| ----------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| Fires once at a known time, no live UI update while app is backgrounded | **`SET_ALARM_CLOCK` trigger** (see [AlarmType guide](#alarmtype-guide))    |
| Fires repeatedly at known intervals                                     | **`SET_ALARM_CLOCK` trigger** with app-side scheduling of the next cycle   |
| Needs a live ticking notification UI while app is backgrounded          | Foreground service (`mediaPlayback` if audio, otherwise reconsider the UX) |
| Streams audio, music, or guided voice                                   | Foreground service with `mediaPlayback`                                    |
| Continuous background work (location, Bluetooth)                        | Foreground service with the matching type from the matrix above            |

**Why `SET_ALARM_CLOCK` is usually the right choice for timers:**

- **OEM-resilient.** Vendor aggressive-kill policies (Xiaomi MIUI, Oppo ColorOS, Huawei EMUI, Vivo FuntouchOS, Samsung OneUI) generally respect `setAlarmClock` even when they drop `setExactAndAllowWhileIdle` and kill foreground services. This is the same primitive the stock Clock app uses.
- **No `foregroundServiceType` to pick.** You avoid the Doze / Play-policy / Android 15 timeout maze entirely.
- **No risk of Play Store rejection** for misusing `mediaPlayback` on a silent timer.
- **No wake lock to manage.** The library's foreground-service path does not acquire a wake lock on your behalf — under Doze on a non-exempt `foregroundServiceType`, the CPU can still suspend with the screen off. `SET_ALARM_CLOCK` wakes the device at fire time regardless of Doze state.

**When a foreground service _is_ the right choice:**

- You need the notification to tick every second while the app is backgrounded (metronome with audio, VoIP call, active GPS track). A `SET_ALARM_CLOCK` trigger fires once at the scheduled time, not continuously.
- You need actual audio playback — use `mediaPlayback`.
- You need continuous location updates — use `location`.

For the specific use case in [invertase/notifee#410](https://github.com/invertase/notifee/issues/410) (rest timer between workout sets, screen off, OEM device), `SET_ALARM_CLOCK` is the recommended path. Pair it with `openPowerManagerSettings()` for defense in depth on OEM devices — see the [OEM Background Restrictions](#oem-background-restrictions) section above.

### Android: `pressAction` defaults to opening the app on tap

On Android, `pressAction` now defaults to `{ id: 'default', launchActivity: 'default' }` when omitted from the notification payload. This means tapping a notification opens the app's main activity by default — matching iOS behavior and eliminating a common footgun where trigger notifications appeared to work but tapping them did nothing after an app kill.

You can still provide an explicit `pressAction` to customize tap behavior:

```typescript
await notifee.displayNotification({
  title: 'Hello',
  body: 'Tap to open',
  android: {
    channelId: 'default',
    pressAction: { id: 'default', launchActivity: 'default' }, // same as the default
  },
});
```

To create a non-tappable notification (e.g. purely informative notifications from a background service), pass `pressAction: null` explicitly:

```typescript
await notifee.displayNotification({
  title: 'Sync in progress',
  body: 'Uploading files...',
  android: {
    channelId: 'default',
    pressAction: null, // notification displays but tapping does nothing
  },
});
```

## New APIs

### Full-Screen Intent availability (Android)

Use `getNotificationSettings()` to check whether the app currently has access to use Full-Screen Intents:

```typescript
import notifee, { AndroidNotificationSetting } from 'react-native-notify-kit';

const settings = await notifee.getNotificationSettings();

if (settings.android.fullScreenIntent === AndroidNotificationSetting.DISABLED) {
  // Full-Screen Intent access is currently unavailable.
}
```

`AndroidNotificationSetting.ENABLED` reports Full-Screen Intent access; it does not guarantee that a particular
notification will be presented full-screen. See [Android Behaviour: Full-screen](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/behaviour#full-screen)
for the full requirements and presentation behavior.

### `shouldShowRequestPermissionRationale` (Android)

`await notifee.shouldShowRequestPermissionRationale()` queries Android's current recommendation
for explanatory UI before requesting `POST_NOTIFICATIONS`. It does not request permission or
change request history. `false` does not prove permanent denial or whether another dialog can
appear, even when `getNotificationSettings()` reports `DENIED`.

On Android 13+ it returns the current Activity's platform result; without an Activity it rejects
with `ERR_NO_ACTIVITY`. Other native failures reject. Below API 33 and on other platforms it
resolves `false` (not applicable). Query again after returning from Settings. Target SDK,
permission declarations and system policy affect Android's behavior. See
[Android Permissions: Explaining a permission request](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/permissions#explaining-a-permission-request)
for a consumer example and platform limitations.

### `setNotificationConfig` (iOS)

Controls whether Notifee intercepts remote (push) notification tap events on iOS.
When using React Native Firebase Messaging alongside Notifee, call this at app startup
to let Firebase handle remote notification taps:

```typescript
import notifee from 'react-native-notify-kit';

await notifee.setNotificationConfig({
  ios: { handleRemoteNotifications: false },
});
```

With `handleRemoteNotifications: false`:

- Remote notifications (FCM) → handled by Firebase Messaging (`onNotificationOpenedApp`, `getInitialNotification`)
- Local Notifee notifications → still handled by Notifee (unchanged)

Default is `true` (backward compatible — Notifee handles everything, same as original Notifee behavior).

## Advanced

### Troubleshooting

#### Scheduled Android trigger notifications do not fire after reboot

Android removes `AlarmManager` registrations during reboot. NotifyKit persists local trigger
notifications and re-arms them through `app.notifee.core.RebootBroadcastReceiver` after a
normal reboot, with a cold-start `BOOT_COUNT` recovery path for devices that delay or suppress
`BOOT_COMPLETED`. If triggers do not return after reboot, check the generated app rather than
only the source manifest:

- Verify the final merged manifest contains `android.permission.RECEIVE_BOOT_COMPLETED`,
  `android.permission.SCHEDULE_EXACT_ALARM`, `app.notifee.core.RebootBroadcastReceiver` with
  `android.intent.action.BOOT_COMPLETED`, `app.notifee.core.NotificationAlarmReceiver`, and
  `io.invertase.notifee.NotifeeInitProvider`.
- For Expo CNG/prebuild apps, these entries normally arrive from the NotifyKit library manifest
  through manifest merge. A custom boot-receiver config plugin is usually unnecessary and can
  break recovery if it replaces the receiver declaration or intent filters.
- Use package-specific logcat output. Do not rely only on `adb logcat -s NOTIFEE`; reboot
  recovery logs use native tags such as `RebootReceiver`, `NotifeeAlarmManager`, `InitProvider`,
  and `AlarmPermissionReceiver`, while Android broadcast logs include your real application ID.
- Compare `adb shell dumpsys alarm` before and after reboot, filtered by your real package name,
  to confirm the pending alarm disappears during reboot and is re-armed afterward.
- Check exact-alarm permission if timing is late. Without permission, NotifyKit falls back to an
  inexact alarm: the trigger is retained, but exact fire timing is not guaranteed.
- Check OEM autostart and background restrictions, especially on Xiaomi/Redmi, Oppo/Realme,
  Huawei/Honor, Vivo/iQOO, and Samsung devices.
- Validate with 1-5 future one-shot `TriggerType.TIMESTAMP` triggers before scaling up to large
  batches such as 50 active triggers.

#### Small icon not showing in Android release builds (falls back to launcher icon)

From 10.1.0, when the resource ID for `android.smallIcon` cannot be resolved at runtime, the library logs a warning and falls back to your app's launcher icon instead of failing the notification display. If you see your launcher icon in a notification where you expected a custom small icon, filter logcat for the `NOTIFEE` tag to find the resolution failure.

Three causes account for the vast majority of reports:

**Asset only in `src/debug/res/`.** When you add a drawable from Android Studio with the "Image Asset" wizard, the IDE sometimes places it under the `debug` variant only. The resource exists in debug builds but disappears in release. Copy or move the asset into `android/app/src/main/res/drawable-*/` (and the density buckets) so it participates in the release build.

**R8 / ProGuard resource shrinking.** Release builds with `shrinkResources true` in the app's `build.gradle` can strip drawables that R8 judges unreferenced from code. Declare the asset as keep in `android/app/src/main/res/raw/keep.xml`:

```xml
<?xml version="1.0" encoding="utf-8"?>
<resources xmlns:tools="http://schemas.android.com/tools"
    tools:keep="@drawable/ic_notification" />
```

**Naming mismatch.** Android resource names are case-sensitive and only accept `[a-z0-9_]`. A string like `smallIcon: 'icNotification'` will not resolve `ic_notification.png`. Rename the `smallIcon` value to match the file on disk exactly.

For Expo CNG/prebuild apps, use the NotifyKit config plugin's `android.icons` option instead of editing generated `android/` directories. It generates the density-specific drawables and writes a resource-shrinker keep rule during prebuild; continue to pass the configured resource `name` to `android.smallIcon`.

For the full procedure on creating a small-icon asset via Android Studio, see [docs/react-native/android/appearance.mdx](docs/react-native/android/appearance.mdx).

#### Custom sounds for push notifications in background or killed state

If you've set `android.sound` and `ios.sound` in `displayNotification(...)` and the custom sound plays only when the app is in foreground, this is expected platform behavior — not a library bug. When a **remote push** (FCM/APNs) arrives while the app is killed, your JavaScript code never runs, so anything you configured client-side is ignored.

The fix is to set the sound in the push payload **server-side**:

- **Android (FCM)**: set `AndroidNotification.sound` in the FCM payload to the name of a sound file bundled in `android/app/src/main/res/raw/`. Make sure the `NotificationChannel` was created with the same sound — the channel sound is immutable after creation, so changing the sound requires creating a channel under a new `channelId`.
- **iOS (APNs)**: either set `aps.sound` directly to the name of a sound file bundled in your app, or — if you need richer rewriting (image attachments, dynamic content) — install the Notification Service Extension and ship the sound under `notifee_options.ios.sound` in the push payload. See [`docs/react-native/ios/remote-notification-support.mdx`](docs/react-native/ios/remote-notification-support.mdx).

An advanced alternative on Android is to switch the backend to an FCM **data-only** payload and call `notifee.displayNotification()` from a headless task — this lets the JS-side `android.sound` win, at the cost of running JS on every push. Most apps should prefer the server-side payload approach.

**Local notifications are different.** This limitation only affects **remote pushes** delivered by FCM/APNs while the app is killed. Notifications scheduled locally via `notifee.displayNotification()` or `notifee.createTriggerNotification()` — for example, a timer firing after the user closed the app — _do_ honor the JS-side `sound` parameter, because the library itself wakes up and presents the notification (via `AlarmManager` on Android or `UNUserNotificationCenter` on iOS). The usual platform rules still apply: on Android the `NotificationChannel` sound is immutable after creation and wins over the per-notification `sound`; on iOS the sound file must be bundled in the app (`.wav`/`.aiff`/`.caf`, under 30 seconds, in the main bundle). For reliable local timer notifications on OEM devices that aggressively kill background work, prefer `AlarmType.SET_ALARM_CLOCK` — see the [Timers: foreground service or `SET_ALARM_CLOCK`?](#timers-foreground-service-or-set_alarm_clock) section.

Reference: [invertase/notifee#927](https://github.com/invertase/notifee/issues/927).

#### Silent pushes and background fetch — handled by Firebase, not by this library

`react-native-notify-kit` hooks into `UNUserNotificationCenterDelegate` on iOS to display notifications and dispatch tap/delivery events to JS. It does **not** hook into `application:didReceiveRemoteNotification:fetchCompletionHandler:` — the iOS entry point for silent pushes (`content-available: 1` with no visible alert) and background fetch. Those paths belong to [`@react-native-firebase/messaging`](https://rnfirebase.io/messaging/usage) via `setBackgroundMessageHandler`.

If a silent push arrives while the app is killed and its only job is to trigger JS code (no notification displayed), subject to iOS's background budget it is handled entirely by Firebase's path — `notifee.onBackgroundEvent` will not fire, by design. If the silent push's JS handler then calls `notifee.displayNotification()`, the subsequent tap on that notification goes through NotifyKit. Register both foreground and background handlers.

Relates to upstream [invertase/notifee#597](https://github.com/invertase/notifee/issues/597) for apps with slow startup. For iOS push interactions, see [FCM Mode](https://docs.page/marcocrupi/react-native-notify-kit/fcm-mode) — see also the note on [#1133](https://github.com/invertase/notifee/issues/1133) in the FCM Mode guide.

#### `Could not resolve app.notifee:core:+` — does not apply to this fork

If you arrived here from a Google search for this error, note: the error is specific
to `@notifee/react-native` (the archived upstream package), where the native core was
distributed as a pre-compiled AAR inside a bundled Maven repo at
`node_modules/@notifee/react-native/android/libs/`. The fork eliminated that
distribution model in 9.2.0 — the core compiles from source as part of the bridge
module, so there is no Maven coordinate to resolve, no `extraMavenRepos` to configure
on Expo, and no `FAIL_ON_PROJECT_REPOS` conflict on RN 0.74+. Migrating from
`@notifee/react-native` to `react-native-notify-kit` removes the error with no
additional `build.gradle` patching, no Android config plugin for this Maven issue,
and no Expo `extraMavenRepos` entry.

References: upstream issues [#1079](https://github.com/invertase/notifee/issues/1079),
[#1226](https://github.com/invertase/notifee/issues/1226),
[#1262](https://github.com/invertase/notifee/issues/1262).

### Manual warmup control

The library automatically pre-warms the foreground service notification path during app startup via `InitProvider`. **Most apps do not need to do anything extra.** However, in certain edge cases the automatic warmup may not be sufficient:

- **Lazy-loaded library** — if `react-native-notify-kit` is code-split or lazy-loaded, `InitProvider` runs but the TurboModule/JS bridge side isn't initialized yet.
- **Post-splash-screen warmup** — apps that want to defer warmup to after the splash screen instead of during `Application.onCreate()`.
- **Low-end devices** — rare cases where the `InitProvider` warmup hasn't finished by the time the user triggers the first notification.

For these cases, call `prewarmForegroundService()` at a moment of your choosing:

```typescript
import notifee from 'react-native-notify-kit';

// Call after splash screen, during onboarding, or before the user
// is likely to trigger a foreground service notification.
await notifee.prewarmForegroundService();
```

**Key facts:**

- **Idempotent** — safe to call multiple times; class loading after the first call is a no-op from ART's perspective.
- **iOS no-op** — resolves immediately on iOS (Android-only optimization).
- **Does NOT start a foreground service** — it only performs class loading and Binder proxy warming. No Google Play policy risk.
- **Best-effort** — internal failures are logged and swallowed; the promise always resolves.

To verify whether calling this method provides a measurable benefit for your app, capture a Perfetto trace with the `notifee:*` trace sections enabled and compare the `notifee:displayNotification` duration with and without the prewarm call.

### Regenerating the Baseline Profile

The library ships a Baseline Profile (`packages/react-native/android/src/main/baseline-prof.txt`) that instructs ART to AOT-compile the notification hot path at install time. This profile should be regenerated after significant changes to the notification display code path.

**Prerequisites:**

- A physical device connected via adb (Pixel 9 Pro XL with Android 16+ recommended) or a running emulator with API 33+
- The smoke app must be buildable (`yarn install` in the repo root)

**Command:**

```bash
bash scripts/generate-baseline-profile.sh
```

The script runs the macrobenchmark test in `apps/smoke/android/baselineprofile/`, captures the profile on the connected device, filters it to library-only rules, and copies it to the library's `src/main/baseline-prof.txt`. Review the generated file for unexpected entries, then commit it.

## Documentation

The full `react-native-notify-kit` documentation is hosted on docs.page and is kept in sync with this repo. It covers the public API, platform guides, FCM Mode, the server SDK, and the `init-nse` CLI.

- [Overview](https://docs.page/marcocrupi/react-native-notify-kit/react-native/overview)
- [Reference](https://docs.page/marcocrupi/react-native-notify-kit/react-native/reference)

### Android

The APIs for Android allow for creating rich, styled and highly interactive notifications. Below you'll find guides that cover the supported Android features.

| Topic                                                                                                                |                                                                                                                                   |
| -------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| [Appearance](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/appearance)                   | Change the appearance of a notification; icons, colors, visibility etc.                                                           |
| [Behaviour](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/behaviour)                     | Customize how a notification behaves when it is delivered to a device; sound, vibration, lights etc.                              |
| [Channels & Groups](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/channels)              | Organize your notifications into channels & groups to allow users to control how notifications are handled on their device.       |
| [Foreground Service](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/foreground-service)   | Long running background tasks can take advantage of an Android Foreground Service to display an on-going, prominent notification. |
| [Grouping & Sorting](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/grouping-and-sorting) | Group and sort related notifications in a single notification pane.                                                               |
| [Interaction](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/interaction)                 | Allow users to interact with your application directly from the notification, with actions.                                       |
| [Progress Indicators](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/progress-indicators) | Show users a progress indicator of an on-going background task, and learn how to keep it updated.                                 |
| [Styles](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/styles)                           | Style notifications to show richer content, such as expandable images/text, or message conversations.                             |
| [Timers](https://docs.page/marcocrupi/react-native-notify-kit/react-native/android/timers)                           | Display counting timers on your notification, useful for on-going tasks such as a phone call, or event time remaining.            |

### iOS

Below you'll find guides that cover the supported iOS features.

| Topic                                                                                                                            |                                                                                                    |
| -------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------- |
| [Appearance](https://docs.page/marcocrupi/react-native-notify-kit/react-native/ios/appearance)                                   | Change how the notification is displayed to your users.                                            |
| [Badges](https://docs.page/marcocrupi/react-native-notify-kit/react-native/ios/badges)                                           | Manage the app icon badge count on iOS devices.                                                    |
| [Behaviour](https://docs.page/marcocrupi/react-native-notify-kit/react-native/ios/behaviour)                                     | Control how notifications behave when they are displayed on a device; sound, critical alerts, etc. |
| [Categories](https://docs.page/marcocrupi/react-native-notify-kit/react-native/ios/categories)                                   | Create & assign categories to notifications.                                                       |
| [Interaction](https://docs.page/marcocrupi/react-native-notify-kit/react-native/ios/interaction)                                 | Handle user interaction with your notifications.                                                   |
| [Permissions](https://docs.page/marcocrupi/react-native-notify-kit/react-native/ios/permissions)                                 | Request permission from your application users to display notifications.                           |
| [Remote Notification Support](https://docs.page/marcocrupi/react-native-notify-kit/react-native/ios/remote-notification-support) | Handle and display remote notifications with Notification Service Extension.                       |

## Trademark Notice

"Notifee" is a trademark of Invertase. This project is not affiliated with, endorsed by, or sponsored by Invertase. The name "Notifee" is used solely to describe the origin and compatibility of this fork, as permitted under nominative fair use.

## License

- See [LICENSE](/LICENSE). This fork remains licensed under Apache-2.0.

---

<p align="center">
  Originally built by Invertase. This fork is independently maintained by Marco Crupi.
</p>
