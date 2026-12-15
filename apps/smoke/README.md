# NotifyKit Bare Smoke

Bare React Native smoke app for `react-native-notify-kit`.

## Scope

- Current fixture target: React Native 0.85.3 with React 19.2.3. See [Environment Support](../../docs/react-native/environment-support.mdx) for consumer requirements and recorded validation.
- Uses `@react-native/*` tooling and `@react-native/jest-preset` 0.85.3.
- Used to validate package resolution, autolinking, New Architecture startup, Android/iOS native builds, local notification basics, and selected runtime checks.
- Android fixture target: `compileSdk = 36`, `targetSdk = 36`, and Gradle wrapper 9.3.1 for the React Native 0.85.3 smoke app.
- This is not the Expo CNG fixture. Expo validation lives in `apps/expo-smoke`.

## Commands

Run from the repository root:

```sh
yarn smoke:start
yarn smoke:android
yarn smoke:ios
```

Run app-local commands from this workspace when needed:

```sh
yarn start
yarn android
yarn ios
```

## Notes

This README documents the fixture only. It is not a consumer installation guide and does not set universal Android SDK or Gradle requirements for apps installing the package.

## iOS startup and deep links

The iOS 15.1+ host uses one UIKit scene, including when built with the iOS 27 SDK.
The app delegate configures Firebase and the React Native factory once. The scene
owns the window. Debug loads `index` from Metro and Release loads `main.jsbundle`.

When RNFirebase receives a background FCM message before a scene connects, the
app initializes the React Native host without a window. The handler in `index.js`
can then run before the first UI mount. The scene reuses the host and passes its
first URL as a root property because the host already captured its launch options.
The hook relies on RNFirebase 21.14's internal `RNFBMessagingDidReceiveRemoteNotification`
notification. Recheck it and the native completion path when updating RNFirebase.

For a [silent update](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app),
use only synthetic data and `apns.payload.aps.contentAvailable: true` in Firebase Admin.
Verify the APNs payload contains `content-available: 1` with no alert, badge or sound.
Use headers `apns-push-type: background` and `apns-priority: 5`. Correlate the native
fetch callback with the RNFirebase handler and completion before opening the app.
iOS may delay or skip delivery. An alert processed by the NSE cannot verify this path.

To check native routing, launch the stopped app with
`notifykit://smoke/run/local-display?id=<unique-id>&callback=<encoded-url>`.
The first connection passes one URL to React Native as the initial URL. Background
the app, then open `notifykit://smoke/verify/displayed?id=<same-id>&callback=<encoded-url>`
in the existing process. Connected scenes forward URLs to the Linking listener.
Use direct device launches with `--payload-url` and check for one result per launch,
the displayed ID and an unchanged PID on warm delivery. A Metro fallback or retry
cannot establish that UIKit delivered the original URL.

## Physical iOS FCM qualification

The ordinary app and `scripts/smoke-ios-device-e2e.sh fcm-token` retain standard
RNFirebase integration. The button and URL share an in-flight request. They wait for
APNs bytes, check them again after fetching FCM and stop after 30 seconds. The token
URL has no Metro replay. A successful callback only proves local token acquisition.
Notification authorization, APNs registration, token association and delivery are
separate checks. In particular, RNFirebase 21.14 selects production in Release even
when a development profile signs the app. Firebase can also set the token from the
profile. The first association wins for identical bytes. Check the actual environment
and use the signed-entitlement qualifier below for controlled delivery tests.

Physical qualification uses a generated driver in an isolated `/tmp` copy:

```sh
# Default callback: a development-signed Release artifact stops before token acquisition.
node scripts/ios-fcm-qualification.js --configuration Release

# Explicit smoke-only correction for the signed APNs environment.
node scripts/ios-fcm-qualification.js --configuration Release \
  --apns-association signed-entitlement --scenario minimal

# Default RNFirebase callback with a Debug artifact.
node scripts/ios-fcm-qualification.js --configuration Debug --scenario minimal

node --test scripts/__tests__/*.test.js
```

Only the driver polls delivered notifications while the app is active. It stops
on resignation and discards results from previous activations.

### Checking the uncommitted B03 candidate

The normal controller requires an empty index and limits local edits to
`scripts/` and this README. For B03, use the direct controller from the repository
root with installed dependencies and Pods. Keep exactly the tracked, unstaged
changes listed in the controller's B03 allowlist. Record the fingerprint before
review and use the independently approved value for the run.

```sh
node scripts/ios-fcm-qualification.js --print-b03-fingerprint
IOS_FCM_TEST_B03_SHA256=<approved-sha256> node --test scripts/__tests__/ios-fcm-*.test.js
node scripts/ios-fcm-qualification.js --b03-fingerprint <approved-sha256> \
  --configuration Release --apns-association signed-entitlement --scenario ios-attachment
```

The test variable applies only to the test harness. If the fingerprint changes,
inspect the difference and repeat review before running on a device.

### Delivery evidence and cleanup

`aps-environment` extracted from the **signed app** determines sandbox/production.
The qualifier also inspects the actual compiled RNFirebase callback. Missing or
unverifiable evidence stops the run. The opt-in correction disables swizzling in
the temporary app and controls the first APNs association through public APIs;
it then deletes the cached FCM token and requests a token after APNs readiness.

One minimal real T0 push must return an FCM message ID and produce matching device
delivery with installed NSE execution evidence before any requested scenario.
T0/configuration failures leave downstream scenarios `NOT_RUN` and return nonzero.
Reports retain token hashes/lengths/times and redacted diagnostics, never full tokens
or credentials. The qualifier removes its generated workspace and stops its drivers
and callback/log processes at closure.
After a device run it reinstalls the signed, unlaunched standard fixture preserved
before diagnostic generation, then removes both temporary artifacts. The restored
fixture uses standard RNFirebase wiring and carries no qualification authorization.
It also restores the fixture's configured auto-init setting through the public API;
the diagnostic setting is not left persisted on the device.

The device wrapper's `fcm-qualify`, `fcm-minimal`, `fcm-ios-attachment`, and F4 `send/all`
use this controller and the existing `send-test-fcm.js` sender. Set
`IOS_FCM_CONFIGURATION=Debug|Release` and, explicitly for the correction,
`IOS_FCM_APNS_ASSOCIATION=signed-entitlement`. Use `IOS_DEVICE_ID` and
`SMOKE_CALLBACK_HOST` when automatic selection is insufficient. NSE attachment
delivery readback does not establish visual attachment rendering.
These automated scenarios verify NSE content delivery with the main app stopped;
they do not certify foreground callbacks, interactions, or visual rendering.

The qualifier embeds its fresh diagnostic JS bundle for both configurations, so
runtime identity does not depend on a separately running Metro server. This affects
only the generated qualification driver; the normal fixture keeps its usual wiring.
