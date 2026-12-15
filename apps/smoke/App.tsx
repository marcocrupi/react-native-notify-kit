import React, { useCallback, useEffect, useState } from 'react';
import {
  ScrollView,
  Text,
  Pressable,
  Platform,
  StyleSheet,
  View,
  Alert,
  AppState,
  Linking,
} from 'react-native';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';
import notifee, {
  TriggerType,
  EventType,
  AndroidImportance,
  AndroidForegroundServiceType,
  AlarmType,
  RepeatFrequency,
} from 'react-native-notify-kit';
import type { FcmRemoteMessage } from 'react-native-notify-kit';
import {
  getMessaging,
  onMessage,
  onNotificationOpenedApp,
  getInitialNotification,
} from '@react-native-firebase/messaging/lib/modular';
import { getSmokeFcmToken } from './smokeFcmToken';
import { Issue92PermissionRaceScreen } from './Issue92PermissionRaceScreen';
import {
  createIssue92Harness,
  r5MonotonicNow,
  smokePermissionAdmission,
  withSmokePermission,
  type Issue92Run,
} from './issue92PermissionRace';
import { DeliveredTestScreen } from './DeliveredTestScreen';
import { Feature15RepeatIntervalScreen } from './Feature15RepeatIntervalScreen';
import { TriggerRaceTestScreen } from './TriggerRaceTestScreen';
import {
  logSmokeEvent,
  logSmokeResult,
  setSmokeResultCallbackUrl,
  smokeErrorReason,
} from './smokeAutomation';
import {
  executeIssue44FgsStopDeepLink,
  extractIssue44FgsStopDeepLink,
} from './issue44FgsStopHarness';
import { executeRebootSmokeDeepLink, extractRebootSmokeDeepLink } from './rebootSmokeHarness';
import { extractIssue81DeepLink, installIssue81SmokeRouter } from './issue81FgsRedeliveryHarness';
import { issue82Harness } from './issue82DataSyncBudgetHarness';
import { createIssue82ArmAdmission } from './issue82ArmAdmission';
import { decode82 } from './issue82Receipt';
import { displayRunLimitSmoke, recordRunLimitSmokeEvent } from './issue82RunLimitSmoke';

// App is imported before index.js registers the default FGS runner.
const issue81Harness = installIssue81SmokeRouter();

// Preserve R5 admission even if App remounts while a native Promise is pending.
const issue92Harness = createIssue92Harness({
  admission: smokePermissionAdmission,
  api: notifee,
  supported: () =>
    Platform.OS === 'android' &&
    Number(Platform.Version) >= 33 &&
    AppState.currentState === 'active',
  now: r5MonotonicNow,
  event: logSmokeEvent,
  result: logSmokeResult,
});

// VERIFY-549 AUTO-RUN FLAG — sed-toggled by scripts/verify-549-fix.sh.
// When true, the app launches directly into the race-test screen and auto-runs
// all scenarios 3 seconds after mount. The script flips this to true, force-stops
// and relaunches the app five times, parses the [RACE549] logcat summary lines,
// and flips the flag back to false before exiting. Leave as `false` in the
// checked-in source so normal development is unaffected.
const VERIFY_549_AUTO_RUN = false;

// Uncomment to test cold start with remote notification handling disabled (fix #912)
// notifee.setNotificationConfig({ ios: { handleRemoteNotifications: false } });

type Section = {
  title: string;
  buttons: Array<{ label: string; onPress: () => void; testID?: string }>;
};

type Screen = 'main' | 'delivered' | 'race549' | 'feature15' | 'issue92-r5';

type Feature15Request = {
  scenario: string;
  nonce: number;
};

type SmokeDeepLinkCallback = {
  callbackUrl?: string;
};

type SmokeGlobal = typeof globalThis & {
  __NOTIFEE_SMOKE_BACKGROUND_HANDLER_REGISTERED__?: boolean;
  __NOTIFEE_SMOKE_HANDLE_URL__?: (url: string) => Promise<void> | null;
};

type SmokeDeepLinkRequest = SmokeDeepLinkCallback &
  (
    | { scenario: 'issue92-r5'; id: string }
    | { scenario: 'fcm-token' }
    | { scenario: 'displayed' }
    | { scenario: 'listener-only' }
    | { scenario: 'local-display'; id?: string }
    | { scenario: 'verify-displayed'; id?: string }
    | { scenario: 'issue69-post-a'; correlationId?: string }
    | { scenario: 'issue69-post-b'; correlationId?: string }
    | { scenario: 'deep-link'; status: 'FAIL'; reason: string; path?: string }
  );

const ISSUE69_NOTIFICATION_A_ID = 'issue69-a';
const ISSUE69_NOTIFICATION_B_ID = 'issue69-b';
const ISSUE69_ACTION_ID = 'issue69-done';

type DisplayedSmokeNotification = {
  id?: string | null;
  notification?: {
    id?: string | null;
    title?: string | null;
    body?: string | null;
    data?: Record<string, unknown> | null;
  } | null;
};

function decodeSmokeComponent(value: string): string {
  try {
    return decodeURIComponent(value.replace(/\+/g, ' '));
  } catch {
    return value;
  }
}

function parseSmokeQuery(queryString: string): Record<string, string> {
  if (queryString.length === 0) {
    return {};
  }

  return queryString.split('&').reduce<Record<string, string>>((query, part) => {
    if (part.length === 0) {
      return query;
    }

    const separatorIndex = part.indexOf('=');
    const rawKey = separatorIndex === -1 ? part : part.slice(0, separatorIndex);
    const rawValue = separatorIndex === -1 ? '' : part.slice(separatorIndex + 1);
    query[decodeSmokeComponent(rawKey)] = decodeSmokeComponent(rawValue);
    return query;
  }, {});
}

function smokeCallbackUrlFromQuery(query: Record<string, string>): string | undefined {
  const callbackUrl = query.callback?.trim();
  return callbackUrl && callbackUrl.length > 0 ? callbackUrl : undefined;
}

function extractSmokeDeepLink(url: string): SmokeDeepLinkRequest | null {
  const prefix = 'notifykit://smoke/';
  if (!url.startsWith(prefix)) {
    return null;
  }

  const rawSmokePath = url.slice(prefix.length).split('#')[0];
  const queryStart = rawSmokePath.indexOf('?');
  const path = queryStart === -1 ? rawSmokePath : rawSmokePath.slice(0, queryStart);
  const queryString = queryStart === -1 ? '' : rawSmokePath.slice(queryStart + 1);
  const query = parseSmokeQuery(queryString);
  const callbackUrl = smokeCallbackUrlFromQuery(query);
  const parts = path.split('/').filter(Boolean).map(decodeSmokeComponent);

  if (parts[0] === 'run') {
    switch (parts[1]) {
      case 'issue92-r5':
        return { scenario: 'issue92-r5', id: query.id ?? '', callbackUrl };
      case 'fcm-token':
        return { scenario: 'fcm-token', callbackUrl };
      case 'displayed':
        return { scenario: 'displayed', callbackUrl };
      case 'listener-only':
        return { scenario: 'listener-only', callbackUrl };
      case 'local-display':
        return { scenario: 'local-display', id: query.id, callbackUrl };
      case 'issue69':
        if (parts[2] === 'post-a') {
          return {
            scenario: 'issue69-post-a',
            correlationId: query.correlationId,
            callbackUrl,
          };
        }
        if (parts[2] === 'post-b') {
          return {
            scenario: 'issue69-post-b',
            correlationId: query.correlationId,
            callbackUrl,
          };
        }
        return {
          scenario: 'deep-link',
          status: 'FAIL',
          reason: 'unsupported_issue69_scenario',
          path,
          callbackUrl,
        };
      default:
        return {
          scenario: 'deep-link',
          status: 'FAIL',
          reason: 'unsupported_run_scenario',
          path,
          callbackUrl,
        };
    }
  }

  if (parts[0] === 'verify' && parts[1] === 'displayed') {
    return { scenario: 'verify-displayed', id: query.id, callbackUrl };
  }

  return {
    scenario: 'deep-link',
    status: 'FAIL',
    reason: 'unsupported_smoke_path',
    path,
    callbackUrl,
  };
}

function normalizeSmokeCorrelationId(id?: string): string | null {
  if (typeof id !== 'string') {
    return null;
  }

  const trimmed = id.trim();
  return trimmed.length > 0 ? trimmed : null;
}

function smokeNotificationIdFor(correlationId: string): string {
  return correlationId.startsWith('smoke-') ? correlationId : `smoke-${correlationId}`;
}

function displayedNotificationId(notification: DisplayedSmokeNotification): string | null {
  const id = notification.id ?? notification.notification?.id;
  return typeof id === 'string' && id.length > 0 ? id : null;
}

function displayedNotificationIds(notifications: DisplayedSmokeNotification[]): string[] {
  return notifications
    .map(displayedNotificationId)
    .filter((id): id is string => typeof id === 'string');
}

function smokeBackgroundHandlerRegistered(): boolean {
  return (globalThis as SmokeGlobal).__NOTIFEE_SMOKE_BACKGROUND_HANDLER_REGISTERED__ === true;
}

function notificationMatchesSmokeCorrelation(
  item: DisplayedSmokeNotification,
  correlationId: string,
): boolean {
  const notification = item.notification;
  const expectedId = smokeNotificationIdFor(correlationId);
  const itemId = displayedNotificationId(item);
  const title = typeof notification?.title === 'string' ? notification.title : '';
  const body = typeof notification?.body === 'string' ? notification.body : '';
  const data = notification?.data ?? {};

  return (
    itemId === correlationId ||
    itemId === expectedId ||
    title.includes(correlationId) ||
    body.includes(correlationId) ||
    data.correlationId === correlationId ||
    data.correlationId === expectedId ||
    data.smokeNotificationId === correlationId ||
    data.smokeNotificationId === expectedId
  );
}

function extractFeature15Scenario(url: string): string | null {
  const prefix = 'notifykit://feature15/run/';
  if (!url.startsWith(prefix)) {
    return null;
  }

  const rawScenario = url.slice(prefix.length).split(/[?#]/)[0];
  if (rawScenario.length === 0) {
    return '';
  }

  try {
    return decodeURIComponent(rawScenario);
  } catch {
    return rawScenario;
  }
}

function extractForegroundFcmTitle(remoteMessage: {
  notification?: { title?: string | null } | null;
  data?: Record<string, unknown> | null;
}): string {
  const serializedOptions = remoteMessage.data?.notifee_options;

  if (typeof serializedOptions === 'string') {
    try {
      const parsed = JSON.parse(serializedOptions) as { title?: unknown };
      if (typeof parsed.title === 'string' && parsed.title.length > 0) {
        return parsed.title;
      }
    } catch {
      // Ignore malformed debug payloads and fall back to raw message fields.
    }
  }

  const dataTitle = remoteMessage.data?.title;
  return (
    remoteMessage.notification?.title ?? (typeof dataTitle === 'string' ? dataTitle : '(no title)')
  );
}

function App({ initialSceneURL }: { initialSceneURL?: string }) {
  // A scene can arrive after a background host has already captured its launch options.
  const getInitialURL = useCallback(
    () => (initialSceneURL ? Promise.resolve(initialSceneURL) : Linking.getInitialURL()),
    [initialSceneURL],
  );
  const [screen, setScreen] = useState<Screen>(VERIFY_549_AUTO_RUN ? 'race549' : 'main');
  const [issue92Run, setIssue92Run] = useState<Issue92Run | null>(null);
  const [feature15Request, setFeature15Request] = useState<Feature15Request | null>(null);
  const log = useCallback((msg: string) => {
    console.log(`[Notifee] ${msg}`);
  }, []);

  // Feature #15 Android smoke harness deep links:
  // notifykit://feature15/run/<scenario>
  useEffect(() => {
    const handleUrl = (url: string) => {
      const scenario = extractFeature15Scenario(url);
      if (scenario == null) {
        return;
      }

      log(`Feature15 deep link scenario: ${scenario}`);
      setScreen('feature15');
      setFeature15Request(prev => ({
        scenario,
        nonce: (prev?.nonce ?? 0) + 1,
      }));
    };

    getInitialURL()
      .then(url => {
        if (url) {
          handleUrl(url);
        }
      })
      .catch((e: unknown) => {
        const message = e instanceof Error ? e.message : String(e);
        log(`Feature15 initial URL error: ${message}`);
      });

    const subscription = Linking.addEventListener('url', event => {
      handleUrl(event.url);
    });

    return () => {
      subscription.remove();
    };
  }, [getInitialURL, log]);

  // Android reboot trigger smoke harness deep links:
  // notifykit://reboot-smoke/schedule?count=1&delaySeconds=300&alarmType=setExactAndAllowWhileIdle
  // notifykit://reboot-smoke/dump
  // notifykit://reboot-smoke/cancel
  useEffect(() => {
    const handleUrl = (url: string) => {
      const request = extractRebootSmokeDeepLink(url);
      if (request == null) {
        return;
      }

      log(`Reboot smoke deep link action: ${request.action}`);
      executeRebootSmokeDeepLink(request).catch((e: unknown) => {
        const message = e instanceof Error ? e.message : String(e);
        console.log(
          `REBOOT-SMOKE:ERROR ${JSON.stringify({
            loggedAt: Date.now(),
            status: 'FAIL',
            action: 'deep-link',
            reason: message,
          })}`,
        );
      });
    };

    getInitialURL()
      .then(url => {
        if (url) {
          handleUrl(url);
        }
      })
      .catch((e: unknown) => {
        const message = e instanceof Error ? e.message : String(e);
        console.log(
          `REBOOT-SMOKE:ERROR ${JSON.stringify({
            loggedAt: Date.now(),
            status: 'FAIL',
            action: 'initial-url',
            reason: message,
          })}`,
        );
      });

    const subscription = Linking.addEventListener('url', event => {
      handleUrl(event.url);
    });

    return () => {
      subscription.remove();
    };
  }, [getInitialURL, log]);

  // Issue #44 Android FGS STOP background harness deep link:
  // notifykit://issue44/fgs-stop?types=microphone,dataSync
  useEffect(() => {
    const handleUrl = (url: string) => {
      const request = extractIssue44FgsStopDeepLink(url);
      if (request == null) {
        return;
      }

      if (
        (globalThis as typeof globalThis & { __NOTIFEE_ISSUE82_ARMED__?: boolean })
          .__NOTIFEE_ISSUE82_ARMED__
      ) {
        logSmokeResult({ scenario: 'issue44-fgs-stop', status: 'FAIL', reason: 'issue82_armed' });
        return;
      }
      if (issue81Harness.isActive()) {
        logSmokeResult({ scenario: 'issue44-fgs-stop', status: 'FAIL', reason: 'issue81_active' });
        return;
      }

      log(`Issue44 FGS stop deep link types: ${request.rawTypes}`);
      executeIssue44FgsStopDeepLink(request).catch((e: unknown) => {
        logSmokeResult({
          scenario: 'issue44-fgs-stop',
          status: 'FAIL',
          reason: smokeErrorReason(e),
        });
      });
    };

    getInitialURL()
      .then(url => {
        if (url) {
          handleUrl(url);
        }
      })
      .catch((e: unknown) => {
        log(`Issue44 initial URL error: ${smokeErrorReason(e)}`);
      });

    const subscription = Linking.addEventListener('url', event => {
      handleUrl(event.url);
    });

    return () => {
      subscription.remove();
    };
  }, [getInitialURL, log]);

  // Preparation only: this Activity path must never run during a negative budget witness.
  useEffect(() => {
    let current = true;
    const admission = createIssue82ArmAdmission({
      appState: AppState,
      arm: (id, valid, session) => issue82Harness.arm(id, () => current && valid(), session),
      rejected: (id, error) =>
        console.log(
          `ISSUE82:ARM_ERROR ${JSON.stringify({
            correlationId: id,
            reason: smokeErrorReason(error),
          })}`,
        ),
    });
    const stateSubscription = AppState.addEventListener('change', () => admission.changed());
    const handleUrl = (url: string) => {
      const match =
        /^notifykit:\/\/issue82\/arm\?correlationId=([a-zA-Z0-9_-]{1,80})(?:&diagnostic=([A-Za-z0-9_-]{1,4000}))?$/.exec(
          url,
        );
      if (!current || !match) {
        return;
      }
      let session;
      try {
        session = match[2] ? JSON.parse(decode82(match[2])) : undefined;
      } catch {
        console.log('ISSUE82:ARM_ERROR invalid_diagnostic_encoding');
        return;
      }
      admission.request(match[1], session);
    };
    void getInitialURL()
      .then(url => {
        if (current && url) {
          handleUrl(url);
        }
      })
      .catch(error => {
        if (current) {
          log(smokeErrorReason(error));
        }
      });
    const subscription = Linking.addEventListener('url', event => handleUrl(event.url));
    return () => {
      current = false;
      admission.dispose();
      stateSubscription.remove();
      subscription.remove();
    };
  }, [getInitialURL, log]);

  // Issue #81 persistent FGS commands (explicit Activity deep link).
  useEffect(() => {
    let current = true;
    const handleUrl = (url: string) => {
      if (!current) {
        return;
      }
      const request = extractIssue81DeepLink(url);
      if (request) {
        void issue81Harness.execute(request).catch(error => {
          if (!current) {
            return;
          }
          console.log(
            `ISSUE81:ERROR ${JSON.stringify({
              correlationId: request.correlationId,
              loggedAt: Date.now(),
              reason: smokeErrorReason(error),
            })}`,
          );
        });
      }
    };
    void getInitialURL()
      .then(url => {
        if (current && url) {
          handleUrl(url);
        }
      })
      .catch(error => {
        if (!current) {
          return;
        }
        log(`Issue81 initial URL error: ${smokeErrorReason(error)}`);
      });
    const subscription = Linking.addEventListener('url', event => handleUrl(event.url));
    return () => {
      current = false;
      subscription.remove();
    };
  }, [getInitialURL, log]);

  // Check initial notification (cold start test for #1128)
  useEffect(() => {
    notifee.getInitialNotification().then(initialNotification => {
      if (initialNotification) {
        console.log(
          `[InitialNotification] id=${initialNotification.notification.id ?? '?'} ` +
            `action=${initialNotification.pressAction?.id ?? 'n/a'} ` +
            `title=${initialNotification.notification.title ?? '?'} ` +
            `input=${initialNotification.input ?? 'n/a'} ` +
            `data=${JSON.stringify(initialNotification.notification.data)}`,
        );
        logSmokeEvent({
          source: 'initial',
          type: 'INITIAL_NOTIFICATION',
          notification: { id: initialNotification.notification.id ?? null },
          pressAction: { id: initialNotification.pressAction?.id ?? null },
        });
        log(`getInitialNotification: ${JSON.stringify(initialNotification)}`);
        Alert.alert(
          'Notifee getInitialNotification',
          `ID: ${initialNotification.notification.id}\n` +
            `Title: ${initialNotification.notification.title}\n` +
            `Data: ${JSON.stringify(initialNotification.notification.data)}`,
        );
      } else {
        log('getInitialNotification: null');
      }
    });
  }, [log]);

  // Create default Android channel at startup
  useEffect(() => {
    if (Platform.OS === 'android') {
      notifee
        .createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        })
        .then(() => log('startup: default channel created'))
        .catch((e: unknown) => {
          const message = e instanceof Error ? e.message : String(e);
          log(`startup: channel error ${message}`);
        });
    }
  }, [log]);

  // F4 HARDWARE E2E: foreground FCM handler using handleFcmMessage
  // (replaces legacy displayNotification path — revert after testing)
  useEffect(() => {
    try {
      const messagingInstance = getMessaging();
      const unsubscribe = onMessage(messagingInstance, async remoteMessage => {
        log(`FCM foreground: ${extractForegroundFcmTitle(remoteMessage)}`);
        try {
          const result = await notifee.handleFcmMessage(remoteMessage as FcmRemoteMessage);
          log(`handleFcmMessage result: ${result ?? 'null'}`);
        } catch (e: unknown) {
          const message = e instanceof Error ? e.message : String(e);
          log(`handleFcmMessage error: ${message}`);
        }
      });
      return unsubscribe;
    } catch (e: unknown) {
      const message = e instanceof Error ? e.message : String(e);
      log(`FCM not available: ${message}`);
    }
  }, [log]);

  // Register foreground event listener with proper cleanup
  useEffect(() => {
    const unsubscribe = notifee.onForegroundEvent(({ type, detail }) => {
      if (recordRunLimitSmokeEvent({ type, detail })) return;
      if (detail.notification?.data?.smokeScenario === 'issue82-datasync-budget') {
        void issue82Harness.handle({ type, detail }, 'foreground');
        return;
      }
      const typeName = EventType[type] || String(type);
      console.log(
        `[ForegroundEvent] type=${typeName} id=${detail.notification?.id ?? '?'} ` +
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
        source: 'foreground',
        type: typeName,
        notification: smokeNotification,
        pressAction: { id: detail.pressAction?.id ?? null },
      });
      if (type === EventType.PRESS || type === EventType.ACTION_PRESS) {
        Alert.alert(
          `Notifee ${typeName} (foreground)`,
          `Title: ${detail.notification?.title}\n` +
            `Action ID: ${detail.pressAction?.id ?? 'n/a'}\n` +
            `Input: ${detail.input ?? 'n/a'}\n` +
            `Data: ${JSON.stringify(detail.notification?.data)}`,
        );
      }
    });
    return unsubscribe;
  }, [log]);

  // RNFB: detect notification tap when app is in background (not killed)
  useEffect(() => {
    const messaging = getMessaging();
    const unsubscribe = onNotificationOpenedApp(messaging, remoteMessage => {
      const data = JSON.stringify(remoteMessage.data ?? {});
      log(`[RNFB] onNotificationOpenedApp: ${data}`);
      Alert.alert('RNFB onNotificationOpenedApp', data);
    });
    return unsubscribe;
  }, [log]);

  // RNFB: detect notification tap when app was killed (cold start)
  useEffect(() => {
    const messaging = getMessaging();
    getInitialNotification(messaging).then(remoteMessage => {
      if (remoteMessage) {
        const data = JSON.stringify(remoteMessage.data ?? {});
        log(`[RNFB] getInitialNotification: ${data}`);
        Alert.alert('RNFB getInitialNotification', data);
      }
    });
  }, [log]);

  const run = useCallback(
    async (label: string, fn: () => Promise<unknown>) => {
      if (
        (issue81Harness.isActive() ||
          (globalThis as typeof globalThis & { __NOTIFEE_ISSUE82_ARMED__?: boolean })
            .__NOTIFEE_ISSUE82_ARMED__) &&
        [
          'startForegroundService',
          'stopForegroundService',
          'startFgsNoType',
          'prewarmForegroundService',
          'startFgsNoOngoing',
        ].includes(label)
      ) {
        log(`${label}: blocked while Issue81 owns the FGS`);
        return;
      }
      try {
        const result = await fn();
        log(`${label}: OK ${result != null ? JSON.stringify(result) : ''}`);
      } catch (e: unknown) {
        const message = e instanceof Error ? e.message : String(e);
        log(`${label}: ERROR ${message}`);
      }
    },
    [log],
  );

  const ensureDefaultAndroidChannel = useCallback(async () => {
    if (Platform.OS !== 'android') {
      return;
    }

    await notifee.createChannel({
      id: 'default',
      name: 'Default Channel',
      importance: AndroidImportance.HIGH,
    });
  }, []);

  const createChannel = () =>
    run('createChannel', () =>
      notifee.createChannel({
        id: 'default',
        name: 'Default Channel',
        importance: AndroidImportance.HIGH,
      }),
    );

  const displayNotification = () =>
    run('displayNotification', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.displayNotification({
        title: 'Test Notification',
        body: `Sent at ${new Date().toLocaleTimeString()}`,
        android: { channelId: 'default' },
      });
    });

  const displayAndroidEventActionNoLaunch = () =>
    run('AndroidEventActionNoLaunch', async () => {
      await ensureDefaultAndroidChannel();
      await notifee.cancelNotification('smoke-action-no-launch');
      return notifee.displayNotification({
        id: 'smoke-action-no-launch',
        title: 'Smoke Action No Launch',
        body: 'Tap NO_LAUNCH_ACTION',
        data: { smokeScenario: 'action-no-launch' },
        android: {
          channelId: 'default',
          pressAction: null,
          actions: [
            {
              title: 'NO_LAUNCH_ACTION',
              pressAction: { id: 'smoke-no-launch-action' },
            },
          ],
        },
      });
    });

  const displayAndroidEventActionWithLaunch = () =>
    run('AndroidEventActionWithLaunch', async () => {
      await ensureDefaultAndroidChannel();
      await notifee.cancelNotification('smoke-action-with-launch');
      return notifee.displayNotification({
        id: 'smoke-action-with-launch',
        title: 'Smoke Action With Launch',
        body: 'Tap LAUNCH_ACTION',
        data: { smokeScenario: 'action-with-launch' },
        android: {
          channelId: 'default',
          pressAction: null,
          actions: [
            {
              title: 'LAUNCH_ACTION',
              pressAction: { id: 'smoke-launch-action', launchActivity: 'default' },
            },
          ],
        },
      });
    });

  const displayAndroidEventPressActionNull = () =>
    run('AndroidEventPressActionNull', async () => {
      await ensureDefaultAndroidChannel();
      await notifee.cancelNotification('smoke-pressaction-null');
      return notifee.displayNotification({
        id: 'smoke-pressaction-null',
        title: 'Smoke PressAction Null',
        body: 'Body tap should not open the app',
        data: { smokeScenario: 'pressaction-null' },
        android: {
          channelId: 'default',
          pressAction: null,
        },
      });
    });

  const displayAndroidEventDefaultBody = () =>
    run('AndroidEventDefaultBody', async () => {
      await ensureDefaultAndroidChannel();
      await notifee.cancelNotification('smoke-default-body');
      return notifee.displayNotification({
        id: 'smoke-default-body',
        title: 'Smoke Default Body',
        body: 'Body tap should open the app',
        data: { smokeScenario: 'default-body' },
        android: { channelId: 'default' },
      });
    });

  // Regression check for #393: notifications created via notifee.displayNotification()
  // hit the Notifee-owned branch of getDisplayedNotifications() on Android, which was
  // NOT touched by the fix. This button exists to verify the `data` field still
  // round-trips through that branch after the fix to the non-Notifee (system-FCM)
  // branch. Flow: press this button → press "getDisplayedNotifications" → the
  // resulting notification's `data` field must equal `{ foo: 'bar', baz: 'qux' }`.
  const displayNotificationWithData = () =>
    run('displayNotificationWithData', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.displayNotification({
        title: 'Local test',
        body: 'Regression check for Notifee-owned branch',
        data: { foo: 'bar', baz: 'qux' },
        android: { channelId: 'default' },
      });
    });

  // === #733: smallIcon fallback (permanent regression guard, 10.1.0) ===
  // Tests the behavior introduced in 10.1.0: when `android.smallIcon` does not resolve
  // to a valid drawable at runtime, the library falls back to the app's launcher icon
  // and logs a warning, instead of letting NotificationCompat.Builder.build() throw
  // IllegalArgumentException. Keep this button permanently — it is the end-to-end
  // regression guard on a real device for the release-build fragility of the smallIcon
  // path (asset only in src/debug/res/, R8 resource shrinking, naming mismatch) that
  // was fragile upstream (invertase/notifee#733) and which the JVM tests
  // (ResourceUtilsFallbackIconTest, NotificationAndroidModelSmallIconFallbackTest) only
  // exercise at unit level.
  //
  // Expected behavior on Android:
  //   - Notification is displayed using the smoke app's launcher icon (no crash).
  //   - `adb logcat -s NOTIFEE:W` shows a single warning line containing the searched
  //     name `does_not_exist_at_runtime_issue_733` and a pointer to the README
  //     Troubleshooting section.
  //
  // On iOS the notification displays without any smallIcon-related behavior (the
  // `android` sub-object is ignored); the regression this test guards is Android-only.
  const testSmallIconFallback = () =>
    run('testSmallIconFallback', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.displayNotification({
        title: 'smallIcon fallback test (#733)',
        body: 'Should appear with launcher icon. Check logcat: adb logcat -s NOTIFEE:W',
        android: {
          channelId: 'default',
          smallIcon: 'does_not_exist_at_runtime_issue_733',
        },
      });
    });

  const cancelAll = () => run('cancelAllNotifications', () => notifee.cancelAllNotifications());

  const requestPermission = () =>
    run('requestPermission', () => withSmokePermission(() => notifee.requestPermission()));

  const getFCMToken = () =>
    run('getFCMToken', async () => {
      const token = await getSmokeFcmToken();
      // Prefixed log for easy grep in `adb logcat` when running the #393
      // manual verification flow.
      if (Platform.OS !== 'ios') console.log('[FCM TOKEN]', token);
      Alert.alert('FCM Token', token);
      return Platform.OS === 'ios' ? undefined : token;
    });

  const runSmokeFcmToken = useCallback(async (callbackUrl?: string) => {
    const report = (result: Parameters<typeof logSmokeResult>[0]) =>
      logSmokeResult(result, Platform.OS === 'ios' ? (callbackUrl ?? null) : undefined);
    try {
      const token = await getSmokeFcmToken();
      const tokenPresent = typeof token === 'string' && token.length > 0;

      if (tokenPresent) {
        if (Platform.OS !== 'ios') console.log('[FCM TOKEN]', token);
        report({
          scenario: 'fcm-token',
          status: 'PASS',
          tokenPresent: true,
        });
        return;
      }

      report({
        scenario: 'fcm-token',
        status: 'FAIL',
        reason: 'token_missing',
        tokenPresent: false,
      });
    } catch (e: unknown) {
      report({
        scenario: 'fcm-token',
        status: 'FAIL',
        reason: smokeErrorReason(e),
        tokenPresent: false,
      });
    }
  }, []);

  const setRemoteOff = () =>
    run('setNotificationConfig(OFF)', () =>
      notifee.setNotificationConfig({ ios: { handleRemoteNotifications: false } }),
    );

  const setRemoteOn = () =>
    run('setNotificationConfig(ON)', () =>
      notifee.setNotificationConfig({ ios: { handleRemoteNotifications: true } }),
    );

  const getSettings = async () => {
    try {
      const settings = await notifee.getNotificationSettings();
      console.log('[Notifee] getNotificationSettings:', JSON.stringify(settings));
      log(`getNotificationSettings: ${JSON.stringify(settings)}`);
      Alert.alert(
        'Notification Settings',
        `authorizationStatus: ${settings.authorizationStatus}\n` +
          `(-1 = NOT_DETERMINED, 0 = DENIED, 1 = AUTHORIZED)`,
      );
    } catch (e: unknown) {
      const message = e instanceof Error ? e.message : String(e);
      log(`getNotificationSettings: ERROR ${message}`);
    }
  };

  const readDisplayedNotificationsForSmoke = useCallback(async () => {
    return (await notifee.getDisplayedNotifications()) as DisplayedSmokeNotification[];
  }, []);

  const getDisplayed = () =>
    run('getDisplayedNotifications', async () => {
      const result = await readDisplayedNotificationsForSmoke();
      // Pretty-printed console.log so the full notification list (including
      // the `data` field populated by the #393 fix on Android) is legible in
      // `adb logcat` without manual JSON reformatting.
      console.log('[DISPLAYED]', JSON.stringify(result, null, 2));
      return result;
    });

  const runSmokeDisplayed = useCallback(async () => {
    try {
      const result = await readDisplayedNotificationsForSmoke();
      const ids = displayedNotificationIds(result);
      console.log('[DISPLAYED]', JSON.stringify(result, null, 2));
      logSmokeResult({
        scenario: 'displayed',
        status: 'PASS',
        count: result.length,
        ids,
      });
    } catch (e: unknown) {
      logSmokeResult({
        scenario: 'displayed',
        status: 'FAIL',
        reason: smokeErrorReason(e),
      });
    }
  }, [readDisplayedNotificationsForSmoke]);

  const runSmokeLocalDisplay = useCallback(
    async (id?: string) => {
      const correlationId = normalizeSmokeCorrelationId(id);
      if (correlationId == null) {
        logSmokeResult({
          scenario: 'local-display',
          status: 'FAIL',
          reason: 'id_missing',
        });
        return;
      }

      const notificationId = smokeNotificationIdFor(correlationId);

      try {
        await ensureDefaultAndroidChannel();
        await notifee.displayNotification({
          id: notificationId,
          title: `Smoke local ${correlationId}`,
          body: `Smoke displayed correlation ${correlationId}`,
          data: {
            smokeScenario: 'local-display',
            correlationId,
            smokeNotificationId: notificationId,
          },
          android: { channelId: 'default' },
        });
        logSmokeResult({
          scenario: 'local-display',
          status: 'PASS',
          id: notificationId,
          correlationId,
        });
      } catch (e: unknown) {
        logSmokeResult({
          scenario: 'local-display',
          status: 'FAIL',
          id: notificationId,
          correlationId,
          reason: smokeErrorReason(e),
        });
      }
    },
    [ensureDefaultAndroidChannel],
  );

  const runSmokeVerifyDisplayed = useCallback(
    async (id?: string) => {
      const correlationId = normalizeSmokeCorrelationId(id);
      if (correlationId == null) {
        logSmokeResult({
          scenario: 'verify-displayed',
          status: 'FAIL',
          reason: 'id_missing',
        });
        return;
      }

      try {
        const result = await readDisplayedNotificationsForSmoke();
        const ids = displayedNotificationIds(result);
        const match = result.find(item => notificationMatchesSmokeCorrelation(item, correlationId));
        const matchedId = match ? displayedNotificationId(match) : null;
        console.log('[DISPLAYED]', JSON.stringify(result, null, 2));

        if (match) {
          logSmokeResult({
            scenario: 'verify-displayed',
            status: 'PASS',
            id: matchedId ?? smokeNotificationIdFor(correlationId),
            correlationId,
            count: result.length,
            ids,
          });
          return;
        }

        logSmokeResult({
          scenario: 'verify-displayed',
          status: 'FAIL',
          id: smokeNotificationIdFor(correlationId),
          correlationId,
          reason: 'displayed_notification_not_found',
          count: result.length,
          ids,
        });
      } catch (e: unknown) {
        logSmokeResult({
          scenario: 'verify-displayed',
          status: 'FAIL',
          id: smokeNotificationIdFor(correlationId),
          correlationId,
          reason: smokeErrorReason(e),
        });
      }
    },
    [readDisplayedNotificationsForSmoke],
  );

  const runIssue69Post = useCallback(
    async (which: 'a' | 'b', rawCorrelationId?: string) => {
      const scenario = `issue69-post-${which}`;
      const correlationId = normalizeSmokeCorrelationId(rawCorrelationId);
      const notificationId = which === 'a' ? ISSUE69_NOTIFICATION_A_ID : ISSUE69_NOTIFICATION_B_ID;
      const title = which === 'a' ? 'Issue 69 A' : 'Issue 69 B';

      if (correlationId == null) {
        logSmokeResult({
          scenario,
          status: 'FAIL',
          id: notificationId,
          reason: 'correlation_id_missing',
        });
        return;
      }

      if (Platform.OS !== 'android') {
        logSmokeResult({
          scenario,
          status: 'FAIL',
          id: notificationId,
          correlationId,
          reason: 'android_only',
        });
        return;
      }

      try {
        await ensureDefaultAndroidChannel();

        if (which === 'a') {
          await notifee.cancelNotification(ISSUE69_NOTIFICATION_A_ID);
          await notifee.cancelNotification(ISSUE69_NOTIFICATION_B_ID);
        }

        await notifee.displayNotification({
          id: notificationId,
          title,
          body: `Run ${correlationId}: tap Done on ${title}`,
          data: {
            smokeScenario: 'issue69',
            which: notificationId,
            correlationId,
          },
          android: {
            channelId: 'default',
            pressAction: null,
            actions: [
              {
                title: 'Done',
                pressAction: { id: ISSUE69_ACTION_ID },
              },
            ],
          },
        });

        logSmokeResult({
          scenario,
          status: 'PASS',
          id: notificationId,
          which: notificationId,
          correlationId,
          pressActionId: ISSUE69_ACTION_ID,
        });
      } catch (e: unknown) {
        logSmokeResult({
          scenario,
          status: 'FAIL',
          id: notificationId,
          which: notificationId,
          correlationId,
          pressActionId: ISSUE69_ACTION_ID,
          reason: smokeErrorReason(e),
        });
      }
    },
    [ensureDefaultAndroidChannel],
  );

  const runSmokeListenerOnly = useCallback(async () => {
    let unsubscribeForeground: (() => void) | undefined;

    try {
      unsubscribeForeground = notifee.onForegroundEvent(() => undefined);
      const foregroundListenerRegistered = typeof unsubscribeForeground === 'function';
      const backgroundHandlerRegistered = smokeBackgroundHandlerRegistered();
      const listenerDetails = {
        foregroundListenerRegistered,
        backgroundHandlerRegistered,
        backgroundHandlerSource: 'apps/smoke/index.js:notifee.onBackgroundEvent',
        nativeCallIntentionallyAvoided: true,
        avoidedApis: [
          'displayNotification',
          'getDisplayedNotifications',
          'createChannel',
          'requestPermission',
          'FCM',
        ],
      };

      if (foregroundListenerRegistered && backgroundHandlerRegistered) {
        logSmokeResult({
          scenario: 'listener-only',
          status: 'PASS',
          details: listenerDetails,
        });
        return;
      }

      logSmokeResult({
        scenario: 'listener-only',
        status: 'FAIL',
        reason: 'listener_registration_incomplete',
        details: listenerDetails,
      });
    } catch (e: unknown) {
      logSmokeResult({
        scenario: 'listener-only',
        status: 'FAIL',
        reason: smokeErrorReason(e),
        details: {
          foregroundListenerRegistered: false,
          backgroundHandlerRegistered: smokeBackgroundHandlerRegistered(),
          nativeCallIntentionallyAvoided: true,
        },
      });
    } finally {
      unsubscribeForeground?.();
    }
  }, []);

  const executeSmokeDeepLink = useCallback(
    async (request: SmokeDeepLinkRequest) => {
      if (Platform.OS === 'ios' && request.scenario === 'fcm-token') {
        return runSmokeFcmToken(request.callbackUrl);
      }
      setSmokeResultCallbackUrl(request.callbackUrl);

      try {
        switch (request.scenario) {
          case 'issue92-r5': {
            const next = issue92Harness.start(request.id);
            if (next) {
              setIssue92Run(next);
              setScreen('issue92-r5');
            }
            break;
          }
          case 'fcm-token':
            await runSmokeFcmToken();
            break;
          case 'displayed':
            await runSmokeDisplayed();
            break;
          case 'listener-only':
            await runSmokeListenerOnly();
            break;
          case 'local-display':
            await runSmokeLocalDisplay(request.id);
            break;
          case 'verify-displayed':
            await runSmokeVerifyDisplayed(request.id);
            break;
          case 'issue69-post-a':
            await runIssue69Post('a', request.correlationId);
            break;
          case 'issue69-post-b':
            await runIssue69Post('b', request.correlationId);
            break;
          case 'deep-link':
            logSmokeResult({
              scenario: 'deep-link',
              status: 'FAIL',
              reason: request.reason,
              path: request.path,
            });
            break;
        }
      } finally {
        setSmokeResultCallbackUrl(null);
      }
    },
    [
      runSmokeDisplayed,
      runSmokeFcmToken,
      runSmokeListenerOnly,
      runSmokeLocalDisplay,
      runSmokeVerifyDisplayed,
      runIssue69Post,
    ],
  );

  // General smoke automation deep links:
  // notifykit://smoke/run/issue92-r5?id=<unique-correlation-id> (explicit Android Activity intent)
  // notifykit://smoke/run/fcm-token
  // notifykit://smoke/run/displayed
  // notifykit://smoke/run/listener-only
  // notifykit://smoke/run/local-display?id=<correlationId>&callback=<encoded-url>
  // notifykit://smoke/verify/displayed?id=<correlationId>&callback=<encoded-url>
  // notifykit://smoke/run/issue69/post-a?correlationId=<correlationId>
  // notifykit://smoke/run/issue69/post-b?correlationId=<correlationId>
  useEffect(() => {
    const smokeGlobal = globalThis as SmokeGlobal;
    const handleUrl = (url: string): Promise<void> | null => {
      const request = extractSmokeDeepLink(url);
      if (request == null) {
        return null;
      }

      log(`Smoke deep link scenario: ${request.scenario}`);
      return executeSmokeDeepLink(request).catch((e: unknown) => {
        logSmokeResult({
          scenario: 'deep-link',
          status: 'FAIL',
          reason: smokeErrorReason(e),
        });
      });
    };

    smokeGlobal.__NOTIFEE_SMOKE_HANDLE_URL__ = handleUrl;

    getInitialURL()
      .then(url => {
        if (url) {
          void handleUrl(url);
        }
      })
      .catch((e: unknown) => {
        log(`Smoke initial URL error: ${smokeErrorReason(e)}`);
      });

    const subscription = Linking.addEventListener('url', event => {
      void handleUrl(event.url);
    });

    return () => {
      if (smokeGlobal.__NOTIFEE_SMOKE_HANDLE_URL__ === handleUrl) {
        delete smokeGlobal.__NOTIFEE_SMOKE_HANDLE_URL__;
      }
      subscription.remove();
    };
  }, [executeSmokeDeepLink, getInitialURL, log]);

  const createTrigger = () =>
    run('createTriggerNotification', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.createTriggerNotification(
        {
          title: 'Scheduled',
          body: 'This was scheduled 10s ago',
          android: { channelId: 'default' },
        },
        { type: TriggerType.TIMESTAMP, timestamp: Date.now() + 10000 },
      );
    });

  // Reboot smoke for upstream #991 + manifest cleanup. Schedules a DAILY trigger
  // at now+2min and a non-repeating TIMESTAMP at now+3min, then leaves the device
  // free for an operator to force-stop the app and reboot. After reboot both
  // notifications must still fire at their original wall-clock times.
  const scheduleRebootSmokeTriggers = () =>
    run('scheduleRebootSmokeTriggers', async () => {
      if (Platform.OS !== 'android') {
        log('scheduleRebootSmokeTriggers: Android-only smoke, skipping on iOS');
        return;
      }
      await notifee.createChannel({
        id: 'default',
        name: 'Default Channel',
        importance: AndroidImportance.HIGH,
      });
      const now = Date.now();
      const dailyTs = now + 2 * 60 * 1000;
      const oneShotTs = now + 3 * 60 * 1000;
      const dailyId = await notifee.createTriggerNotification(
        {
          id: 'reboot-smoke-daily',
          title: 'Reboot smoke (DAILY)',
          body: 'Scheduled at ' + new Date(dailyTs).toISOString(),
          android: { channelId: 'default' },
        },
        {
          type: TriggerType.TIMESTAMP,
          timestamp: dailyTs,
          repeatFrequency: RepeatFrequency.DAILY,
          alarmManager: { type: AlarmType.SET_EXACT_AND_ALLOW_WHILE_IDLE },
        },
      );
      const oneShotId = await notifee.createTriggerNotification(
        {
          id: 'reboot-smoke-oneshot',
          title: 'Reboot smoke (one-shot)',
          body: 'Scheduled at ' + new Date(oneShotTs).toISOString(),
          android: { channelId: 'default' },
        },
        {
          type: TriggerType.TIMESTAMP,
          timestamp: oneShotTs,
          alarmManager: { type: AlarmType.SET_EXACT_AND_ALLOW_WHILE_IDLE },
        },
      );
      log(
        '[REBOOT-SMOKE] scheduled daily=' +
          dailyId +
          ' fire=' +
          new Date(dailyTs).toISOString() +
          ' oneshot=' +
          oneShotId +
          ' fire=' +
          new Date(oneShotTs).toISOString(),
      );
    });

  const getBadge = () => run('getBadgeCount', () => notifee.getBadgeCount());

  const setBadge = () => run('setBadgeCount(5)', () => notifee.setBadgeCount(5));

  const displayWithData = () =>
    run('displayWithData', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.displayNotification({
        title: 'Test #1128',
        body: 'Tap me to check data',
        data: { screen: 'profile', userId: '42' },
        android: { channelId: 'default' },
      });
    });

  const displayWithoutPressAction = () =>
    run('displayWithoutPressAction', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.displayNotification({
        title: 'Test #1128 (no pressAction)',
        body: 'Tap me - no pressAction set',
        data: { screen: 'settings', testId: 'no-press-action' },
        android: { channelId: 'default' },
      });
    });

  const displayDelayedNoPressAction = () =>
    run('displayDelayedNoPressAction', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.createTriggerNotification(
        {
          title: 'Test #1128 (no pressAction)',
          body: 'Tap me - no pressAction set',
          data: { screen: 'settings', testId: 'no-press-action' },
          android: { channelId: 'default' },
        },
        {
          type: TriggerType.TIMESTAMP,
          timestamp: Date.now() + 10000,
          alarmManager: { type: AlarmType.SET_EXACT_AND_ALLOW_WHILE_IDLE },
        },
      );
    });

  const displayWithPressAction = () =>
    run('displayWithPressAction', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.displayNotification({
        title: 'Test #1128 (with pressAction)',
        body: 'Tap me to check cold start data',
        data: { screen: 'profile', userId: '42' },
        android: {
          channelId: 'default',
          pressAction: { id: 'default', launchActivity: 'default' },
        },
      });
    });

  const displayDelayedNullPressAction = () =>
    run('displayDelayedNullPressAction', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.createTriggerNotification(
        {
          title: 'Opt-out test (pressAction: null)',
          body: 'Tap should NOT open the app',
          data: { testId: 'null-press-action' },
          android: {
            channelId: 'default',
            pressAction: null,
          },
        },
        {
          type: TriggerType.TIMESTAMP,
          timestamp: Date.now() + 10000,
          alarmManager: { type: AlarmType.SET_EXACT_AND_ALLOW_WHILE_IDLE },
        },
      );
    });

  const displayDelayedWithPressAction = () =>
    run('displayDelayedWithPressAction', async () => {
      if (Platform.OS === 'android') {
        await notifee.createChannel({
          id: 'default',
          name: 'Default Channel',
          importance: AndroidImportance.HIGH,
        });
      }
      return notifee.createTriggerNotification(
        {
          title: 'Test #1128 delayed (with pressAction)',
          body: 'Tap me after killing app',
          data: { screen: 'profile', userId: '42' },
          android: {
            channelId: 'default',
            pressAction: { id: 'default', launchActivity: 'default' },
          },
        },
        {
          type: TriggerType.TIMESTAMP,
          timestamp: Date.now() + 10000,
          alarmManager: { type: AlarmType.SET_EXACT_AND_ALLOW_WHILE_IDLE },
        },
      );
    });

  const startForegroundService = () =>
    run('startForegroundService', async () => {
      await notifee.createChannel({
        id: 'default',
        name: 'Default Channel',
        importance: AndroidImportance.HIGH,
      });
      return notifee.displayNotification({
        title: 'Foreground Service',
        body: 'Running as shortService (3 min timeout)',
        android: {
          channelId: 'default',
          ongoing: true,
          asForegroundService: true,
          foregroundServiceTypes: [
            AndroidForegroundServiceType.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE,
          ],
        },
      });
    });

  const stopForegroundService = () =>
    run('stopForegroundService', () => notifee.stopForegroundService());

  const startFgsNoType = () =>
    run('startFgsNoType', async () => {
      await notifee.createChannel({
        id: 'default',
        name: 'Default Channel',
        importance: AndroidImportance.HIGH,
      });
      return notifee.displayNotification({
        title: 'FGS (no type)',
        body: 'Should abort immediately on API 34+',
        android: {
          channelId: 'default',
          ongoing: true,
          asForegroundService: true,
        },
      });
    });

  const prewarmFgs = () =>
    run('prewarmForegroundService', () => notifee.prewarmForegroundService());

  const startFgsNoOngoing = () =>
    run('startFgsNoOngoing', async () => {
      await notifee.createChannel({
        id: 'default',
        name: 'Default Channel',
        importance: AndroidImportance.HIGH,
      });
      return notifee.displayNotification({
        title: 'FGS (no ongoing)',
        body: 'ongoing not set — should auto-default to true',
        android: {
          channelId: 'default',
          asForegroundService: true,
          foregroundServiceTypes: [
            AndroidForegroundServiceType.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE,
          ],
        },
      });
    });

  const sections: Section[] = [
    {
      title: 'Issue #82 public run limit (API 35+)',
      buttons: [
        {
          label: 'Run limit: default disabled',
          onPress: () => displayRunLimitSmoke(false).catch(console.error),
        },
        {
          label: 'Run limit: opt in 60s',
          onPress: () => displayRunLimitSmoke(true).catch(console.error),
        },
        {
          label: 'Run limit: update same ID',
          onPress: () => displayRunLimitSmoke(false, true).catch(console.error),
        },
        {
          label: 'Run limit: explicit STOP',
          onPress: () => notifee.stopForegroundService().catch(console.error),
        },
      ],
    },
    {
      title: 'Issue 82 dataSync diagnostics',
      buttons: [
        {
          label: 'Arm notification controls (visible preparation only)',
          onPress: () => {
            void issue82Harness
              .arm(`manual-${Date.now()}`)
              .catch(error => log(smokeErrorReason(error)));
          },
        },
      ],
    },
    {
      title: 'Permissions',
      buttons: [{ label: 'requestPermission', onPress: requestPermission }],
    },
    {
      title: 'Firebase',
      buttons: [{ label: 'getFCMToken', onPress: getFCMToken }],
    },
    {
      title: 'Remote Notification Config (iOS)',
      buttons: [
        { label: 'RNFB Mode (Remote OFF)', onPress: setRemoteOff },
        { label: 'Notifee Mode (Remote ON)', onPress: setRemoteOn },
      ],
    },
    {
      title: 'Channels',
      buttons: [{ label: 'createChannel (Android)', onPress: createChannel }],
    },
    {
      title: 'Foreground Service',
      buttons: [
        {
          label: 'Start Foreground Service',
          onPress: startForegroundService,
          testID: 'fgs-trigger-button',
        },
        { label: 'Stop Foreground Service', onPress: stopForegroundService },
        { label: 'Prewarm FGS', onPress: prewarmFgs },
        { label: 'Start FGS (no type)', onPress: startFgsNoType },
        { label: 'Start FGS (no ongoing)', onPress: startFgsNoOngoing },
      ],
    },
    {
      title: 'Notifications',
      buttons: [
        { label: 'displayNotification', onPress: displayNotification },
        { label: 'displayNotification (with data) [#393]', onPress: displayNotificationWithData },
        { label: 'Test #733: smallIcon fallback', onPress: testSmallIconFallback },
        { label: 'cancelAllNotifications', onPress: cancelAll },
        { label: 'getDisplayedNotifications', onPress: getDisplayed },
        { label: 'getNotificationSettings', onPress: getSettings },
      ],
    },
    {
      title: 'Android Event Dispatch',
      buttons: [
        { label: 'Android Event: Action no launch', onPress: displayAndroidEventActionNoLaunch },
        {
          label: 'Android Event: Action with launch',
          onPress: displayAndroidEventActionWithLaunch,
        },
        {
          label: 'Android Event: PressAction null immediate',
          onPress: displayAndroidEventPressActionNull,
        },
        { label: 'Android Event: Default body tap', onPress: displayAndroidEventDefaultBody },
      ],
    },
    {
      title: 'Triggers',
      buttons: [
        { label: 'createTriggerNotification (+10s)', onPress: createTrigger },
        {
          label: 'Reboot smoke: DAILY +2m / one-shot +3m [#991]',
          onPress: scheduleRebootSmokeTriggers,
          testID: 'reboot-smoke-button',
        },
      ],
    },
    {
      title: 'Badge',
      buttons: [
        { label: 'getBadgeCount (iOS)', onPress: getBadge },
        { label: 'setBadgeCount(5) (iOS)', onPress: setBadge },
      ],
    },
    {
      title: 'DELIVERED Test (9.3.0)',
      buttons: [{ label: 'Open DELIVERED Test', onPress: () => setScreen('delivered') }],
    },
    {
      title: 'Issue #549 Race Test',
      buttons: [{ label: 'Open #549 Race Test', onPress: () => setScreen('race549') }],
    },
    {
      title: 'Feature #15 Repeat Interval Tests',
      buttons: [{ label: 'Open Feature #15 Tests', onPress: () => setScreen('feature15') }],
    },
    {
      title: 'Bug #1128 Tests',
      buttons: [
        { label: 'Display with Data', onPress: displayWithData },
        { label: 'Display without pressAction', onPress: displayWithoutPressAction },
        { label: 'Display Delayed (no pressAction)', onPress: displayDelayedNoPressAction },
        { label: 'Display with pressAction', onPress: displayWithPressAction },
        { label: 'Display Delayed (with pressAction)', onPress: displayDelayedWithPressAction },
        { label: 'Delayed (pressAction: null opt-out)', onPress: displayDelayedNullPressAction },
      ],
    },
  ];

  if (screen === 'issue92-r5' && issue92Run) {
    return (
      <Issue92PermissionRaceScreen
        key={issue92Run.id}
        run={issue92Run}
        onBack={() => {
          if (!issue92Harness.isBusy()) setScreen('main');
        }}
      />
    );
  }

  if (screen === 'delivered') {
    return (
      <SafeAreaProvider>
        <DeliveredTestScreen onBack={() => setScreen('main')} />
      </SafeAreaProvider>
    );
  }

  if (screen === 'race549') {
    return (
      <SafeAreaProvider>
        <TriggerRaceTestScreen onBack={() => setScreen('main')} autoRun={VERIFY_549_AUTO_RUN} />
      </SafeAreaProvider>
    );
  }

  if (screen === 'feature15') {
    return (
      <SafeAreaProvider>
        <Feature15RepeatIntervalScreen
          onBack={() => setScreen('main')}
          request={feature15Request}
        />
      </SafeAreaProvider>
    );
  }

  return (
    <SafeAreaProvider>
      <SafeAreaView style={styles.container}>
        <Text style={styles.title}>Notifee Smoke Test</Text>
        <ScrollView style={styles.sectionsContainer}>
          {sections.map(section => (
            <View key={section.title} style={styles.section}>
              <Text style={styles.sectionTitle}>{section.title}</Text>
              <View style={styles.sectionButtons}>
                {section.buttons.map(b => (
                  <Pressable
                    key={b.label}
                    testID={b.testID}
                    style={({ pressed }) => [styles.button, pressed && styles.buttonPressed]}
                    onPress={b.onPress}
                    android_ripple={{ color: 'rgba(255,255,255,0.3)' }}
                  >
                    <Text style={styles.buttonText}>{b.label}</Text>
                  </Pressable>
                ))}
              </View>
            </View>
          ))}
        </ScrollView>
      </SafeAreaView>
    </SafeAreaProvider>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, padding: 16, backgroundColor: '#f5f5f5' },
  title: { fontSize: 20, fontWeight: 'bold', marginBottom: 12 },
  sectionsContainer: { flex: 1 },
  section: { marginBottom: 12 },
  sectionTitle: {
    fontSize: 14,
    fontWeight: '700',
    color: '#555',
    textTransform: 'uppercase',
    letterSpacing: 0.5,
    marginBottom: 6,
    paddingLeft: 8,
    borderLeftWidth: 3,
    borderLeftColor: '#007AFF',
  },
  sectionButtons: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  button: {
    backgroundColor: '#007AFF',
    paddingHorizontal: 12,
    paddingVertical: 8,
    borderRadius: 6,
  },
  buttonPressed: { opacity: 0.7 },
  buttonText: { color: '#fff', fontSize: 13 },
});

export default App;
