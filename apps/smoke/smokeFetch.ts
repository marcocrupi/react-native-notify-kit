import { NativeModules } from 'react-native';
import notifee, { FcmRemoteMessage } from 'react-native-notify-kit';

type Message = FcmRemoteMessage & { foreground?: boolean };
type Result = 'newData' | 'noData' | 'failed';
type FetchBridge = {
  next(): Promise<string | null>;
  claim(id: string): Promise<(Message & { expiresAtMs: number }) | null>;
  finish(id: string, result: Result): void;
};

export async function handleSmokeFetch(message: Message) {
  // Captured at receipt. A foreground transition while JS starts must never
  // turn a silent fetch or an NSE-handled background alert into a local post.
  if (message.foreground && message.notification) {
    return notifee.handleFcmMessage(message);
  }
  notifee.buildFcmNotification(message);
  return null;
}

export async function runFetch(
  native: Pick<FetchBridge, 'claim' | 'finish'>,
  id: string,
  handle: (message: Message) => Promise<string | null>,
) {
  let result: Result;
  try {
    const message = await native.claim(id);
    if (!message) return; // already expired or claimed
    const { expiresAtMs, ...payload } = message;
    if (!Number.isFinite(expiresAtMs) || Date.now() >= expiresAtMs) result = 'failed';
    else result = (await handle(payload)) === null ? 'noData' : 'newData';
  } catch {
    result = 'failed';
  }
  native.finish(id, result);
}

// One outstanding receive, independent handlers. The native side buffers
// arrivals before JS starts and expires them even if JS never starts.
export async function listenForSmokeFetches(native: FetchBridge = NativeModules.SmokeMessaging) {
  for (;;) {
    const id = await native.next();
    if (!id) return;
    runFetch(native, id, handleSmokeFetch).catch(() =>
      console.error('Smoke fetch reply unavailable'),
    );
  }
}
