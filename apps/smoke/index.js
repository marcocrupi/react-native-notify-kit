/**
 * @format
 */

// ============================================================
// F4 HARDWARE E2E — TEMPORARY WIRING
// Revert via: git checkout apps/smoke/index.js apps/smoke/App.tsx
// See docs/f4-hardware-execution-runbook.md section B8
// ============================================================

import '@react-native-firebase/app';
import '@react-native-firebase/messaging';
import {
  getMessaging,
  setBackgroundMessageHandler,
} from '@react-native-firebase/messaging/lib/modular';
import { Alert, AppRegistry, DeviceEventEmitter, Platform } from 'react-native';
import notifee, { EventType } from 'react-native-notify-kit';
import App from './App';
import { listenForSmokeFetches } from './smokeFetch';
import { name as appName } from './app.json';
import { logSmokeEvent } from './smokeAutomation';
import { issue82Harness } from './issue82DataSyncBudgetHarness';
import { isRunLimitSmokeRunner, recordRunLimitSmokeEvent } from './issue82RunLimitSmoke';

// Smoke-only signed receipt transport. Never dispatches START or STOP.
DeviceEventEmitter.addListener('Issue82SignedReceipt', payload => {
  issue82Harness.receiveReceipt(payload?.correlationId, payload?.wire).catch(error => {
    console.log('ISSUE82:RECEIPT_TRANSPORT_REJECTED', String(error));
  });
});

// Build a reverse map from numeric EventType values to readable names.
// Uses the runtime enum object as single source of truth.
const EVENT_NAMES = Object.fromEntries(
  Object.entries(EventType)
    .filter(([, v]) => typeof v === 'number')
    .map(([name, value]) => [value, name]),
);

// Handle notification events when the app is in the background or killed.
// Must be registered before AppRegistry.registerComponent().
notifee.onBackgroundEvent(async ({ type, detail }) => {
  if (recordRunLimitSmokeEvent({ type, detail })) return;
  if (await issue82Harness.handle({ type, detail })) {
    return;
  }
  const typeName = EVENT_NAMES[type] ?? String(type);
  console.log(
    `[BackgroundEvent] type=${typeName} id=${detail.notification?.id ?? '?'} ` +
      `action=${detail.pressAction?.id ?? 'n/a'} ` +
      `title=${detail.notification?.title ?? '?'} ` +
      `input=${detail.input ?? 'n/a'} ` +
      `data=${JSON.stringify(detail.notification?.data)}`,
  );
  const smokeNotification = {
    id: detail.notification?.id ?? null,
    data: detail.notification?.data ?? null,
  };
  logSmokeEvent({
    source: 'background',
    type: typeName,
    notification: smokeNotification,
    pressAction: { id: detail.pressAction?.id ?? null },
  });
  Alert.alert(
    `BackgroundEvent (${typeName})`,
    `ID: ${detail.notification?.id}\n` +
      `Title: ${detail.notification?.title}\n` +
      `Action ID: ${detail.pressAction?.id ?? 'n/a'}\n` +
      `Input: ${detail.input ?? 'n/a'}\n` +
      `Data: ${JSON.stringify(detail.notification?.data)}`,
  );
});
globalThis.__NOTIFEE_SMOKE_BACKGROUND_HANDLER_REGISTERED__ = true;

// Register a foreground service runner for notifications displayed with
// android.asForegroundService = true. The runner receives the notification
// and must return a Promise that resolves when the service work is done.
// Android-only API — no-op on iOS but guarded for clarity.
if (Platform.OS === 'android') {
  notifee.registerForegroundService(notification => {
    if (isRunLimitSmokeRunner(notification)) {
      console.log('RUN_LIMIT_PUBLIC_RUNNER', notification.id);
      return new Promise(() => {});
    }
    const alarmRun = notification.data?.run;
    if (
      notification.data?.smokeScenario === 'issue82-alarm-poc' &&
      typeof alarmRun === 'string' &&
      /^[a-zA-Z0-9_-]{1,80}$/.test(alarmRun) &&
      notification.id === `issue82-alarm-${alarmRun}`
    ) {
      // Keep diagnostic work pending when JS is alive. Native AlarmManager owns expiry;
      // no JS timer or completion callback is needed for demotion or conditional stop.
      return new Promise(() => {});
    }
    const issue82Work = issue82Harness.runner(notification);
    if (issue82Work) {
      return issue82Work;
    }
    return new Promise(resolve => {
      console.log('[ForegroundService] started for', notification.id);
      // Resolve immediately for smoke testing; real apps do long-running work here.
      resolve();
    });
  });
}

// F4 HARDWARE E2E: configure handleFcmMessage defaults
notifee.setFcmConfig({
  defaultChannelId: 'default',
  defaultPressAction: { id: 'default', launchActivity: 'default' },
  fallbackBehavior: 'display',
});

// F4 HARDWARE E2E: background FCM handler using handleFcmMessage
if (Platform.OS === 'ios') {
  listenForSmokeFetches().catch(() => console.error('Smoke fetch bridge unavailable'));
} else {
  const messagingInstance = getMessaging();
  setBackgroundMessageHandler(messagingInstance, async remoteMessage => {
    console.log('[BGHandler] received:', JSON.stringify(remoteMessage.data ?? {}));
    try {
      const result = await notifee.handleFcmMessage(remoteMessage);
      console.log('[BGHandler] handleFcmMessage result:', result);
      return result;
    } catch (e) {
      console.error('[BGHandler] handleFcmMessage error:', e);
    }
  });
}

AppRegistry.registerComponent(appName, () => App);
