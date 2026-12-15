/**
 * FCM wire contract — shared between the server SDK (Node) and the upcoming
 * Phase 2 client `handleFcmMessage`. Types only, no runtime code.
 *
 * This module is the single source of truth for the shape of `notifee_options`
 * embedded in FCM data / APNs payloads. Both sides (server builder, client
 * reader) import from here to guarantee parity.
 *
 * NOT a public API. Consumers should use `react-native-notify-kit/server` for
 * building payloads and the main `react-native-notify-kit` module for client
 * handling. The `internal/` directory exists to hold cross-module contracts
 * that are not for end users.
 */

// Numeric wire values of the public AndroidLaunchActivityFlag enum (0 through 20).
export type NotifyKitAndroidLaunchActivityFlag =
  | 0
  | 1
  | 2
  | 3
  | 4
  | 5
  | 6
  | 7
  | 8
  | 9
  | 10
  | 11
  | 12
  | 13
  | 14
  | 15
  | 16
  | 17
  | 18
  | 19
  | 20;

export type NotifyKitPressAction = {
  id: string;
  launchActivity?: string;
  mainComponent?: string;
  launchActivityFlags?: NotifyKitAndroidLaunchActivityFlag[];
};

export type NotifyKitAndroidInput = {
  allowFreeFormInput?: boolean;
  allowGeneratedReplies?: boolean;
  choices?: string[];
  editableChoices?: boolean;
  placeholder?: string;
};

export type NotifyKitAndroidAction = {
  title: string;
  pressAction: NotifyKitPressAction;
  icon?: string;
  input?: true | NotifyKitAndroidInput;
};

export type NotifyKitAndroidStyle =
  | { type: 'BIG_TEXT'; text: string; title?: string; summary?: string }
  | {
      type: 'BIG_PICTURE';
      picture: string;
      title?: string;
      summary?: string;
      largeIcon?: string | null;
    };

export type NotifyKitAndroidConfig = {
  channelId?: string;
  smallIcon?: string;
  largeIcon?: string;
  circularLargeIcon?: boolean;
  color?: string;
  pressAction?: NotifyKitPressAction | null;
  actions?: NotifyKitAndroidAction[];
  style?: NotifyKitAndroidStyle;
  showTimestamp?: boolean;
  timestamp?: number;
};

export type NotifyKitIosAttachment = {
  url: string;
  /** Attachment name on the wire. Maps to id for local display. */
  identifier?: string;
};

export type NotifyKitIosInterruptionLevel = 'passive' | 'active' | 'timeSensitive' | 'critical';

export type NotifyKitIosConfig = {
  sound?: string;
  categoryId?: string;
  threadId?: string;
  interruptionLevel?: NotifyKitIosInterruptionLevel;
  attachments?: NotifyKitIosAttachment[];
};

export type NotifyKitNotification = {
  /**
   * Optional public notification identifier. It is serialized in the _v:1
   * options blob and used by NotifyKit display, events, readback and cancel.
   * It also defaults the FCM transport collapse key (Android `collapseKey`,
   * iOS `apns-collapse-id`) unless `options.collapseKey` is explicitly set.
   * Collapse key precedence (Rule 7):
   *   1. `options.collapseKey` if set
   *   2. `notification.id` if set
   *   3. Omitted (no collapse behaviour)
   *
   * Collapse controls transport coalescing. It does not guarantee replacement
   * of a notification that has already been delivered.
   */
  id?: string;
  title: string;
  subtitle?: string;
  body: string;
  data?: Record<string, string>;
  android?: NotifyKitAndroidConfig;
  ios?: NotifyKitIosConfig;
};

export type NotifyKitOptions = {
  androidPriority?: 'high' | 'normal';
  iosBadgeCount?: number;
  ttl?: number;
  collapseKey?: string;
};

export type NotifyKitPayloadInput = {
  token?: string;
  topic?: string;
  condition?: string;
  notification: NotifyKitNotification;
  options?: NotifyKitOptions;
};

export type ApnsInterruptionLevel = 'passive' | 'active' | 'time-sensitive' | 'critical';

export type NotifyKitAndroidOutput = {
  priority: 'high' | 'normal';
  collapseKey?: string;
  ttl?: number;
};

export type NotifyKitApnsAps = {
  alert: { title: string; body: string; subtitle?: string };
  sound?: string;
  category?: string;
  'mutable-content': 1;
  'thread-id'?: string;
  'interruption-level'?: ApnsInterruptionLevel;
  badge?: number;
};

export type NotifyKitApnsHeaders = {
  'apns-push-type': 'alert';
  'apns-priority': '10';
  'apns-collapse-id'?: string;
  'apns-expiration'?: string;
};

export type NotifyKitApnsPayload = {
  aps: NotifyKitApnsAps;
  notifee_options: string;
  notifee_data?: string;
};

export type NotifyKitApnsOutput = {
  headers: NotifyKitApnsHeaders;
  payload: NotifyKitApnsPayload;
};

type NotifyKitPayloadTarget =
  | { token: string; topic?: never; condition?: never }
  | { topic: string; token?: never; condition?: never }
  | { condition: string; token?: never; topic?: never };

export type NotifyKitPayloadOutput = NotifyKitPayloadTarget & {
  data: Record<string, string>;
  android: NotifyKitAndroidOutput;
  apns: NotifyKitApnsOutput;
  sizeBytes: number;
};

export type SerializedNotifeeOptions = {
  _v: 1;
  id?: string;
  title: string;
  subtitle?: string;
  body: string;
  android?: NotifyKitAndroidConfig;
  ios?: NotifyKitIosConfig;
};

// Android output must never carry a `notification` field (the server enforces
// data-only delivery for Android to prevent FCM from auto-displaying). This
// invariant is exercised at runtime by the `never includes a notification
// field` test in buildPayload.test.ts and is enforced structurally by the
// shape of NotifyKitAndroidOutput above.
