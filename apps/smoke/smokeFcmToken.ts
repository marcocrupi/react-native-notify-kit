import { Platform } from 'react-native';
import {
  getAPNSToken,
  getMessaging,
  getToken,
  onTokenRefresh,
} from '@react-native-firebase/messaging/lib/modular';

let pending: Promise<string> | undefined;

export function getSmokeFcmToken(): Promise<string> {
  const messaging = getMessaging();
  if (Platform.OS !== 'ios') return getToken(messaging);
  // Share the in-flight check only. Always acquire again on the next request.
  pending ??= acquireToken(messaging).finally(() => {
    pending = undefined;
  });
  return pending;
}

async function acquireToken(messaging: ReturnType<typeof getMessaging>): Promise<string> {
  let phase = 'apns';
  const timeoutMs = 30000;
  const deadline = Date.now() + timeoutMs;
  let expired = false;
  function checkDeadline() {
    // When JS resumes, a native response can run before the timeout task.
    if (expired || Date.now() >= deadline) throw new Error(phase + '_timeout');
  }
  let latest: string | undefined;
  let timer: ReturnType<typeof setTimeout>;
  const unsubscribe = onTokenRefresh(messaging, token => {
    latest = token;
  });

  // Bound APNs and FCM together, leaving 15s for delivery to the 45s wrapper.
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => {
      expired = true;
      reject(new Error(phase + '_timeout'));
    }, timeoutMs);
  });

  async function request() {
    // This app auto-registers at didFinish. RNFB 21 has no APNs-ready event and a
    // second registerDeviceForRemoteMessages can lose its callback to a prior timer.
    // Read Firebase's APNs bytes under one deadline, including the registered-but-nil gap.
    let apns: string | null = null;
    while (!apns) {
      checkDeadline();
      try {
        apns = await getAPNSToken(messaging);
        phase = 'apns';
      } catch (error) {
        if ((error as { code?: string })?.code !== 'messaging/unregistered') throw error;
        phase = 'unregistered';
      }
      checkDeadline();
      if (!apns) await new Promise<void>(resolve => setTimeout(resolve, 200));
    }
    phase = 'fcm';
    latest = undefined;
    const token = await getToken(messaging);
    checkDeadline();
    if (typeof token !== 'string' || !token) throw new Error('token_missing');
    if (apns !== (await getAPNSToken(messaging))) throw new Error('apns_changed');
    checkDeadline();
    if (latest !== undefined && latest !== token) throw new Error('fcm_changed');
    return token;
  }

  try {
    return await Promise.race([request(), timeout]);
  } finally {
    clearTimeout(timer!);
    unsubscribe();
  }
}
