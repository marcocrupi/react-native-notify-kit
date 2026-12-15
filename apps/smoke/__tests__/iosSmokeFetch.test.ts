import notifee from 'react-native-notify-kit';
import { runFetch, listenForSmokeFetches } from '../smokeFetch';

test('a late callback or unavailable JS cannot promote an expired fetch', async () => {
  const native = { claim: jest.fn(async () => null), finish: jest.fn() };
  const handle = jest.fn();
  await runFetch(native, 'expired', handle);
  expect(handle).not.toHaveBeenCalled();
  expect(native.finish).not.toHaveBeenCalled();
});

test('overlapping work settles after processing, including errors and no data', async () => {
  const native = {
    claim: jest.fn(async () => ({ data: {}, expiresAtMs: Date.now() + 2000 })),
    finish: jest.fn(),
  };
  let release!: () => void;
  const slow = new Promise<string>(resolve => {
    release = () => resolve('posted');
  });
  const a = runFetch(native, 'a', () => slow);
  await runFetch(native, 'b', async () => null);
  await runFetch(native, 'c', async () => {
    throw new Error('test');
  });
  expect(native.finish.mock.calls).toEqual([
    ['b', 'noData'],
    ['c', 'failed'],
  ]);
  release();
  await a;
  expect(native.finish.mock.calls[2]).toEqual(['a', 'newData']);
});

test('JS resumed after native claim expiry never starts the handler', async () => {
  const native = {
    claim: jest.fn(async () => ({ data: {}, expiresAtMs: Date.now() - 1 })),
    finish: jest.fn(),
  };
  const handle = jest.fn(async () => 'late');
  await runFetch(native, 'expired', handle);
  expect(handle).not.toHaveBeenCalled();
  expect(native.finish.mock.calls).toEqual([['expired', 'failed']]);
});

test('listen while a foreground display is pending, leave silent and background messages invisible', async () => {
  const ids = ['active', 'silent', 'suspended'];
  let release!: () => void;
  jest.mocked(notifee.handleFcmMessage).mockImplementationOnce(
    () =>
      new Promise(resolve => {
        release = () => resolve('displayed');
      }),
  );
  const build = jest.spyOn(notifee, 'buildFcmNotification').mockReturnValue(null);
  const native = {
    next: async () => ids.shift() ?? null,
    claim: async (id: string) => ({
      foreground: id !== 'suspended',
      expiresAtMs: Date.now() + 25000,
      notification: id === 'silent' ? undefined : { title: id },
      messageId: id,
    }),
    finish: jest.fn(),
  };
  await listenForSmokeFetches(native);
  await Promise.resolve();
  expect(native.finish.mock.calls).toEqual([
    ['silent', 'noData'],
    ['suspended', 'noData'],
  ]);
  expect(build).toHaveBeenCalledTimes(2);
  expect(notifee.handleFcmMessage).toHaveBeenCalledTimes(1);
  release();
  await new Promise<void>(resolve => setImmediate(resolve));
  expect(native.finish.mock.calls[2]).toEqual(['active', 'newData']);
  build.mockRestore();
});
