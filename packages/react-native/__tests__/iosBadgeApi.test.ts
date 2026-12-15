import NotifeeApiModule from 'react-native-notify-kit/src/NotifeeApiModule';
import { setPlatform } from './testSetup';
// @ts-ignore Jest mock
import { mockNotifeeNativeModule as native } from 'react-native-notify-kit/src/NotifeeNativeModule';
jest.mock('react-native-notify-kit/src/NotifeeNativeModule');
const api = new NotifeeApiModule({
  version: 'test',
  nativeModuleName: 'NotifeeApiModule',
  nativeEvents: [],
});
beforeEach(() => {
  jest.clearAllMocks();
  setPlatform('ios');
});
describe.each(['setBadgeCount', 'incrementBadgeCount', 'decrementBadgeCount'] as const)(
  '%s',
  name => {
    test.each([NaN, Infinity, -Infinity, 2 ** 63, Number.MAX_VALUE, -1, null, false, '2'])(
      'rejects invalid %s before invoking native',
      value => {
        expect(() => api[name](value as number)).toThrow();
        expect(native[name]).not.toHaveBeenCalled();
      },
    );
    test.each([1, 2.5, Number.MAX_SAFE_INTEGER, 2 ** 63 - 1024])('preserves %s', async value => {
      const promise = Promise.resolve();
      native[name].mockReturnValueOnce(promise);
      expect(api[name](value)).toBe(promise);
      await promise;
      expect(native[name]).toHaveBeenCalledWith(Math.round(value));
    });
    test('propagates original rejection', async () => {
      const error = new Error('test');
      native[name].mockRejectedValueOnce(error);
      await expect(api[name](1)).rejects.toBe(error);
    });
    test('android bypass remains', async () => {
      setPlatform('android');
      await expect(api[name](NaN)).resolves.toBeUndefined();
      expect(native[name]).not.toHaveBeenCalled();
    });
  },
);
test('default deltas and accepted zero', () => {
  api.setBadgeCount(0);
  api.incrementBadgeCount();
  api.decrementBadgeCount();
  expect(native.setBadgeCount).toHaveBeenCalledWith(0);
  expect(native.incrementBadgeCount).toHaveBeenCalledWith(1);
  expect(native.decrementBadgeCount).toHaveBeenCalledWith(1);
});
test('invalid zero deltas', () => {
  expect(() => api.incrementBadgeCount(0)).toThrow();
  expect(() => api.decrementBadgeCount(0)).toThrow();
});
test('read preserves original rejection', async () => {
  const err = new Error('read');
  native.getBadgeCount.mockRejectedValueOnce(err);
  await expect(api.getBadgeCount()).rejects.toBe(err);
});
test('Android read is zero', async () => {
  setPlatform('android');
  await expect(api.getBadgeCount()).resolves.toBe(0);
  expect(native.getBadgeCount).not.toHaveBeenCalled();
});
