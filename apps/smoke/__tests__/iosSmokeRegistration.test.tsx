import React from 'react';
import { Linking, NativeModules, Platform } from 'react-native';
import { act, create, ReactTestRenderer } from 'react-test-renderer';
import {
  getAPNSToken,
  getToken,
  onTokenRefresh,
  registerDeviceForRemoteMessages,
} from '@react-native-firebase/messaging/lib/modular';
import App from '../App';

const registration = jest.fn();
const apns = jest.mocked(getAPNSToken);
const token = jest.mocked(getToken);
const register = jest.mocked(registerDeviceForRemoteMessages);
const refresh = jest.mocked(onTokenRefresh);
const unsubscribe = jest.fn();
const post = jest.fn(async (_url: string, _request: { body: string }) => ({}));
const link = (id: string) =>
  'notifykit://smoke/run/fcm-token?callback=' + encodeURIComponent('https://example.invalid/' + id);
const originalFetch = globalThis.fetch;
const platform = Platform.OS;
let root: ReactTestRenderer;
const route = (id: string) => (globalThis as any).__NOTIFEE_SMOKE_HANDLE_URL__(link(id));
function outcome() {
  return post.mock.calls.map(([url, request]) => [url, JSON.parse(request.body)]);
}
async function mount(initialSceneURL?: string) {
  await act(async () => {
    root = create(<App initialSceneURL={initialSceneURL} />);
  });
}
beforeEach(() => {
  jest.useFakeTimers();
  NativeModules.SmokeMessaging = { registration };
  registration.mockReset().mockResolvedValue({ state: 'sandbox', generation: 1 });
  jest.clearAllMocks();
  Object.defineProperty(Platform, 'OS', { configurable: true, value: 'ios' });
  globalThis.fetch = post as unknown as typeof globalThis.fetch;
  jest.spyOn(Linking, 'getInitialURL').mockResolvedValue(null);
  apns.mockReset().mockResolvedValue('ab');
  token.mockReset().mockResolvedValue('synthetic');
  refresh.mockReset().mockReturnValue(unsubscribe);
  register.mockReset().mockResolvedValue(undefined);
});
afterEach(async () => {
  await act(async () => {
    root?.unmount();
  });
  globalThis.fetch = originalFetch;
  Object.defineProperty(Platform, 'OS', { configurable: true, value: platform });
  jest.restoreAllMocks();
  jest.useRealTimers();
});
test('a scene URL after background startup is consumed once and warm URLs still run', async () => {
  await mount(link('first'));
  expect(token).toHaveBeenCalledTimes(1);
  expect(Linking.getInitialURL).not.toHaveBeenCalled();
  await route('second');
  expect(token).toHaveBeenCalledTimes(2);
  expect(post).toHaveBeenCalledTimes(2);
});
test('ordinary initial URL and cached token still require current APNs proof', async () => {
  jest.mocked(Linking.getInitialURL).mockResolvedValue(link('cold'));
  await mount();
  expect(token).toHaveBeenCalledTimes(1);
  expect(apns).toHaveBeenCalledTimes(2);
  expect(register).not.toHaveBeenCalled();
  expect(outcome()[0][1].status).toBe('PASS');
  expect(JSON.stringify(outcome())).not.toContain('synthetic');
});
test('waits for registration, coalesces overlapping URL requests and keeps callback ownership', async () => {
  await mount();
  apns.mockRejectedValueOnce({ code: 'messaging/unregistered' }).mockResolvedValueOnce(null);
  const results = [route('one'), route('two')];
  await jest.advanceTimersByTimeAsync(200);
  expect(token).not.toHaveBeenCalled();
  expect(register).not.toHaveBeenCalled();
  await jest.advanceTimersByTimeAsync(200);
  await Promise.all(results);
  expect(token).toHaveBeenCalledTimes(1);
  expect(outcome().map(([url]) => url)).toEqual([
    'https://example.invalid/one',
    'https://example.invalid/two',
  ]);
  expect(unsubscribe).toHaveBeenCalledTimes(1);
});
test('callbacks are distinct even when APNs was ready', async () => {
  await mount();
  await Promise.all([route('one'), route('two')]);
  expect(outcome().map(([url]) => url)).toEqual([
    'https://example.invalid/one',
    'https://example.invalid/two',
  ]);
  expect(token).toHaveBeenCalledTimes(1);
});
test('registered with delayed APNs bytes waits until available', async () => {
  await mount();
  apns.mockResolvedValueOnce(null).mockResolvedValueOnce(null);
  const pending = route('delayed');
  await jest.advanceTimersByTimeAsync(1);
  expect(token).not.toHaveBeenCalled();
  await jest.advanceTimersByTimeAsync(1500);
  await pending;
  expect(outcome()[0][1].status).toBe('PASS');
});
test('an APNs read failure is terminal and does not request FCM', async () => {
  await mount();
  apns.mockRejectedValueOnce(new Error('APNs read failed'));
  await route('denied');
  expect(token).not.toHaveBeenCalled();
  expect(outcome()[0][1]).toMatchObject({ status: 'FAIL', reason: 'registration_error' });
});
test.each(['apns', 'fcm'] as const)(
  'deadline stops late %s work and a subsequent call can succeed',
  async stage => {
    await mount();
    let finish!: (value: string) => void;
    const late = new Promise<string>(resolve => {
      finish = resolve;
    });
    (stage === 'apns' ? apns : token).mockReturnValueOnce(late);
    const pending = route('timeout');
    await jest.advanceTimersByTimeAsync(35000);
    expect(outcome()[0][1]).toMatchObject({ status: 'FAIL', reason: stage + '_timeout' });
    await pending;
    await route('retry');
    finish('late');
    await jest.advanceTimersByTimeAsync(100);
    expect(token).toHaveBeenCalledTimes(stage === 'apns' ? 1 : 2);
    expect(outcome().map(([, r]) => r.status)).toEqual(['FAIL', 'PASS']);
    expect(unsubscribe).toHaveBeenCalledTimes(2);
  },
);
test('stale APNs, missing FCM and FCM refresh during the fetch cannot pass', async () => {
  await mount();
  apns.mockResolvedValueOnce('ab').mockResolvedValueOnce('cd');
  await route('stale');
  token.mockResolvedValueOnce('');
  await route('missing');
  token.mockImplementationOnce(async () => {
    refresh.mock.calls[refresh.mock.calls.length - 1][1]('updated');
    return 'old';
  });
  await route('refreshed');
  expect(outcome().map(([, r]) => r.reason)).toEqual([
    'apns_changed',
    'token_missing',
    'fcm_changed',
  ]);
});
test('unchanged Android token path', async () => {
  Object.defineProperty(Platform, 'OS', { configurable: true, value: 'android' });
  await mount();
  await route('android');
  expect(token).toHaveBeenCalledTimes(1);
  expect(apns).not.toHaveBeenCalled();
  expect(register).not.toHaveBeenCalled();
  expect(outcome()[0][1].status).toBe('PASS');
});
test('a JS pause cannot let a late registration beat a queued timeout', async () => {
  await mount();
  apns.mockImplementationOnce(async () => {
    jest.setSystemTime(Date.now() + 31000);
    return 'ab';
  });
  await route('resume');
  expect(token).not.toHaveBeenCalled();
  expect(outcome()[0][1].reason).toBe('apns_timeout');
});
test('APNs absence remains bounded even if registration had already resolved', async () => {
  await mount();
  apns.mockResolvedValue(null);
  const pending = route('absent');
  await jest.advanceTimersByTimeAsync(31000);
  await pending;
  expect(outcome()[0][1].reason).toBe('apns_timeout');
  expect(apns.mock.calls.length).toBeLessThanOrEqual(151);
  expect(token).not.toHaveBeenCalled();
  expect(unsubscribe).toHaveBeenCalledTimes(1);
});
test('an FCM refresh matching the in-flight response is valid', async () => {
  await mount();
  token.mockImplementationOnce(async () => {
    refresh.mock.calls[0][1]('new');
    return 'new';
  });
  await route('refresh');
  expect(outcome()[0][1].status).toBe('PASS');
});

test('unregistered and registered without a token are distinct, then a late callback can recover', async () => {
  await mount();
  apns.mockRejectedValue({ code: 'messaging/unregistered' });
  const first = route('first');
  await jest.advanceTimersByTimeAsync(31000);
  await first;
  expect(outcome()[0][1].reason).toBe('unregistered_timeout');
  const second = route('second');
  await jest.advanceTimersByTimeAsync(11000);
  apns.mockResolvedValue('ab');
  await jest.advanceTimersByTimeAsync(200);
  await second;
  expect(outcome()[1][1].status).toBe('PASS');
  expect(token).toHaveBeenCalledTimes(1);
  expect(register).not.toHaveBeenCalled();
});

test.each(['failed', 'mismatch', 'unknown', 'production', undefined])(
  'cached bytes cannot qualify registration with state %s',
  async state => {
    await mount();
    registration.mockResolvedValue({ state, generation: 1 });
    await route('mismatch');
    expect(token).not.toHaveBeenCalled();
    expect(outcome()[0][1].status).toBe('FAIL');
  },
);

test('pending association gates cached bytes and generation detects ABA rotation', async () => {
  await mount();
  registration.mockResolvedValueOnce({ state: 'pending' });
  const result = route('pending');
  await jest.advanceTimersByTimeAsync(100);
  expect(token).not.toHaveBeenCalled();
  await jest.advanceTimersByTimeAsync(200);
  await result;
  expect(outcome()[0][1].status).toBe('PASS');
  token.mockImplementationOnce(async () => {
    registration.mockResolvedValue({ state: 'sandbox', generation: 3 });
    return 'synthetic';
  });
  await route('rotate');
  expect(outcome()[1][1].status).toBe('FAIL');
});

test('native SDK error text is never included in an iOS token receipt', async () => {
  await mount();
  token.mockRejectedValueOnce(new Error('SDK detail with synthetic-token-value'));
  await route('sdk');
  expect(outcome()[0][1].status).toBe('FAIL');
  expect(JSON.stringify(outcome())).not.toContain('synthetic-token-value');
});
