# react-native-notify-kit/server

Server-side Firebase Admin-compatible FCM message builder for [`react-native-notify-kit`](../README.md). Runs in Node.js 22+ (backends, Firebase Cloud Functions). **Zero runtime dependencies.**

Use it to construct payloads that the client-side `handleFcmMessage` handler can consume — Android receives data-only messages routed through `setBackgroundMessageHandler`, iOS receives alert-style APNs payloads that a Notification Service Extension reads from the `notifee_options` key.

For the full end-to-end guide (client setup, iOS NSE scaffolding, migration, troubleshooting), see [`docs/fcm-mode.mdx`](../../../docs/fcm-mode.mdx).

## Install

Bundled with `react-native-notify-kit` — import from the `/server` subpath:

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
    android: {
      channelId: 'orders',
      smallIcon: 'ic_notification',
      showTimestamp: true,
      timestamp: Date.now(),
      pressAction: { id: 'open-order' },
    },
    ios: {
      sound: 'default',
      interruptionLevel: 'timeSensitive',
      attachments: [{ url: 'https://cdn.example.com/map.png', identifier: 'map' }],
    },
  },
  options: {
    androidPriority: 'high',
    iosBadgeCount: 3,
    ttl: 3600,
  },
});

await admin.messaging().send(message);
```

`options.ttl` is expressed in seconds. Pass the message directly to Firebase Admin without an adapter or a manual unit conversion.

Android `showTimestamp` and `timestamp` stay inside the `_v: 1` `notifee_options` blob and are reconstructed client-side using the existing Android notification semantics. They are not Firebase Admin `android.notification` fields; the Android message remains data-only.

## API

### `buildNotifyKitPayload(input: NotifyKitPayloadInput): NotifyKitPayloadOutput`

Main entry point. Validates the input, serializes the `notifee_options` blob, and returns a Firebase Admin-compatible message with an `android` half (data-only) and an `apns` half (alert + `mutable-content: 1`). Firebase Admin serializes the message to the FCM HTTP v1 request format. Routing field (`token` / `topic` / `condition`) is passed through from the input; exactly one must be provided.

The returned object also carries a **non-enumerable** `sizeBytes` field — accessible for your own diagnostics, invisible to `JSON.stringify` so it never leaks to FCM.

### `buildAndroidPayload(input, context): NotifyKitAndroidOutput`

Builds the Android half only: `{ priority: 'high' | 'normal', collapseKey?: string, ttl?: number }`. The public `options.ttl` input is expressed in seconds; the Firebase Admin-compatible `android.ttl` output is expressed in milliseconds. Use when composing a custom message (rare).

### `buildIosApnsPayload(input, context): NotifyKitApnsOutput`

Builds the iOS APNs half only: `{ headers, payload }` with the `aps` object, `notifee_options` blob, and optional `notifee_data`. When TTL is set, `apns-expiration` is an absolute UNIX epoch timestamp in seconds. Use when composing a custom message.

### `serializeNotifeeOptions(input): string`

Returns the JSON-serialized `notifee_options` blob: `{ _v: 1, id?, title, body, subtitle?, android?, ios? }`. Optional `id` is the public NotifyKit notification identity, separate from the transport collapse key. The optional `subtitle` is top-level; supported Android fields include `circularLargeIcon`, `BIG_TEXT` `title` / `summary`, `BIG_PICTURE` `title` / `summary` / `largeIcon` (string or explicit `null`), body `pressAction` (including explicit `null`), and actions with `icon`, the supported press-action fields, and `input: true` or an `AndroidInput` object. See the [interaction contract](../../../docs/fcm-mode.mdx#body-press-actions-and-action-buttons) for the exact fields and reply semantics. Use when you want the blob string directly (e.g., to send via a non-FCM transport while preserving the wire contract).

### Types

The Server SDK exports these types. Derive the attachment type from the iOS configuration.

```ts
import type {
  NotifyKitPayloadInput,
  NotifyKitPayloadOutput,
  NotifyKitNotification,
  NotifyKitOptions,
  NotifyKitAndroidConfig,
  NotifyKitIosConfig,
} from 'react-native-notify-kit/server';

type NotifyKitIosAttachment = NonNullable<NotifyKitIosConfig['attachments']>[number];
```

Full type definitions are in [`docs/fcm-mode.mdx#server-sdk-reference`](../../../docs/fcm-mode.mdx#server-sdk-reference).

## Behavior

- **Android** messages are delivered **data-only** — the FCM SDK never auto-displays them. The client handler owns rendering.
- **iOS** messages use APNs alert delivery with `mutable-content: 1`, so the Notification Service Extension can read `notifee_options`. Delivery and extension execution depend on iOS.
- All payloads carry a `_v: 1` version field in `notifee_options` for forward compatibility.
- `notification.id` is preserved in `notifee_options` as the public NotifyKit identity for display, events, readback, and cancel. Collapse is separate: the effective transport key is `options.collapseKey ?? notification.id`, or omitted when both are absent. Transport coalescing does not guarantee replacement of a notification already delivered. See [identity and collapse](../../../docs/fcm-mode.mdx#notification-identity-and-transport-collapse).
- If the serialized payload approaches FCM's 4 KB limit, a `console.warn` is emitted (non-fatal). The exact byte count is also available via `output.sizeBytes` — non-enumerable, so it doesn't serialize into the FCM wire payload.

## Validation

All validation happens synchronously in `buildNotifyKitPayload`. Errors thrown as `Error` objects with the `[react-native-notify-kit/server]` prefix. The complete list of error messages lives in [`docs/fcm-mode.mdx#validation-rules`](../../../docs/fcm-mode.mdx#validation-rules); highlights:

- Exactly one of `token`, `topic`, `condition` required.
- `notification.title` and `notification.body` are required non-empty strings.
- `notification.data` values must be strings (use `JSON.stringify` for complex values).
- `notifee_options` and `notifee_data` are reserved and rejected in user `data`.
- `options.ttl` must be a **positive** integer in seconds (zero is rejected — omit to use FCM default).
- Each iOS attachment must be an object with a string `url` starting with `https://`. The optional `identifier` must be a string when defined. Omit it for automatic naming. The extension attempts only the first entry. Rebuild the extension with the updated helper to preserve a custom name from this SDK.
- `options.iosBadgeCount` must be a non-negative integer.
- The effective APNs collapse ID (`options.collapseKey ?? notification.id`) must be at most **64 UTF-8 bytes**; a separate valid `collapseKey` does not impose this limit on `notification.id`.
- Android body `pressAction` accepts absence, explicit `null`, or a supported object. Actions require a `title` and press action; `input: false` is rejected for new payloads.

## Limitations

- **Limited deep runtime validation of `notification.android` / `notification.ios` sub-objects.** The Server SDK validates `android.circularLargeIcon`, the supported Android style shape and fields, body and action press actions, action icons and inputs, alongside checks such as duplicate Android action IDs, iOS attachment URLs and attachment identifiers. Other nested fields (`channelId`, `smallIcon`, `color`, `sound`, `categoryId`, etc.) rely on TypeScript structural typing. JavaScript consumers bypassing TypeScript should validate them. Broader deep runtime validation is planned.
- **Style types are limited to `BIG_TEXT` and `BIG_PICTURE`.** `MESSAGING`, `INBOX`, and `CALL` styles are available via the client `displayNotification` but not yet wired through the server SDK — their richer schemas (person avatars, reply actions) need forward-compatible versioning before the wire contract is frozen.
- **FCM 4 KB hard limit.** The serialized message is capped at 4 KB by FCM. The SDK warns at ~3500 bytes — reduce `data` keys or body length, or switch to a nudge-then-fetch pattern for large payloads.

## See also

- [Full FCM Mode guide](../../../docs/fcm-mode.mdx) — architecture, NSE setup, migration, troubleshooting.
- [Main README](../README.md) — Notifee's full client API surface.
- [CHANGELOG](../../../CHANGELOG.md) — release history.
