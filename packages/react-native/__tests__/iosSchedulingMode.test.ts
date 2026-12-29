import path from 'path';
import ts from 'typescript';
import notifee, {
  AlarmType,
  RepeatFrequency,
  TimestampTrigger,
  TriggerType,
} from 'react-native-notify-kit';
// @ts-expect-error The native module mock exposes its spies to Jest.
import { mockNotifeeNativeModule as native } from 'react-native-notify-kit/src/NotifeeNativeModule';
import { setPlatform } from './testSetup';

jest.mock('react-native-notify-kit/src/NotifeeNativeModule');

describe('createTriggerNotification with iosSchedulingMode', () => {
  const notification = { id: 'weekly-reminder', title: 'Reminder', body: 'Weekly reminder' };
  const trigger: TimestampTrigger = {
    type: TriggerType.TIMESTAMP,
    timestamp: Date.now() + 60_000,
    repeatFrequency: RepeatFrequency.WEEKLY,
  };

  beforeEach(() => {
    setPlatform('ios');
    native.createTriggerNotification.mockReset().mockResolvedValue(undefined);
  });

  test('preserves the exact legacy payload when omitted or undefined', async () => {
    for (const input of [trigger, { ...trigger, iosSchedulingMode: undefined }]) {
      await notifee.createTriggerNotification(notification, input);
      expect(native.createTriggerNotification.mock.lastCall[1]).toStrictEqual({
        ...trigger,
        repeatInterval: 1,
        alarmManager: { type: AlarmType.SET_EXACT_AND_ALLOW_WHILE_IDLE },
      });
    }
  });

  test.each(['rolling', 'native'] as const)(
    'forwards %s and preserves public identity',
    async iosSchedulingMode => {
      const input = Object.freeze({ ...trigger, iosSchedulingMode });
      await expect(notifee.createTriggerNotification(notification, input)).resolves.toBe(
        notification.id,
      );
      expect(native.createTriggerNotification).toHaveBeenCalledWith(
        expect.objectContaining(notification),
        expect.objectContaining({ ...input, repeatInterval: 1 }),
      );
    },
  );

  test('rejects custom native intervals before dispatch', () => {
    expect(() =>
      notifee.createTriggerNotification(notification, {
        ...trigger,
        iosSchedulingMode: 'native',
        repeatInterval: 2,
      }),
    ).toThrow("notifee.createTriggerNotification(*) 'trigger.iosSchedulingMode'");
    expect(native.createTriggerNotification).not.toHaveBeenCalled();
  });

  test('propagates a native scheduling rejection without retrying as rolling', async () => {
    const error = new Error('incompatible first occurrence');
    native.createTriggerNotification.mockRejectedValueOnce(error);
    await expect(
      notifee.createTriggerNotification(notification, {
        ...trigger,
        iosSchedulingMode: 'native',
      }),
    ).rejects.toBe(error);
    expect(native.createTriggerNotification).toHaveBeenCalledTimes(1);
    expect(native.createTriggerNotification.mock.lastCall[1].iosSchedulingMode).toBe('native');
  });

  test('Android ignores valid iOS options, including for a monthly custom interval', async () => {
    setPlatform('android');
    const monthly = { ...trigger, repeatFrequency: RepeatFrequency.MONTHLY, repeatInterval: 3 };
    await notifee.createTriggerNotification(notification, monthly);
    const expected = native.createTriggerNotification.mock.lastCall[1];
    for (const iosSchedulingMode of ['rolling', 'native'] as const) {
      await notifee.createTriggerNotification(notification, { ...monthly, iosSchedulingMode });
      expect(native.createTriggerNotification.mock.lastCall[1]).toStrictEqual(expected);
    }
    expect(native.createTriggerNotification).toHaveBeenCalledTimes(3);
  });
});

// Jest transpiles with diagnostics disabled. Compile a consumer against the public source entry point.
test('TimestampTrigger accepts only the two optional iOS modes', () => {
  const root = path.resolve(__dirname, '../../..');
  const config = ts.readConfigFile(path.join(root, 'tsconfig.json'), ts.sys.readFile);
  const { options } = ts.parseJsonConfigFileContent(config.config, ts.sys, root);
  options.paths = {
    ...options.paths,
    'react-native-notify-kit': [path.resolve(__dirname, '../src/index.ts')],
  };
  const file = path.join(__dirname, 'iosSchedulingMode.consumer.ts');
  const source = `
    import notifee, { TimestampTrigger, RepeatFrequency, TriggerType } from 'react-native-notify-kit';
    const trigger: TimestampTrigger = {
      type: TriggerType.TIMESTAMP,
      timestamp: Date.now() + 60_000,
      repeatFrequency: RepeatFrequency.WEEKLY,
    };
    notifee.createTriggerNotification({}, trigger);
    notifee.createTriggerNotification({}, { ...trigger, iosSchedulingMode: 'native' });
    notifee.createTriggerNotification({}, { ...trigger, iosSchedulingMode: 'rolling' });
    // @ts-expect-error unsupported mode
    trigger.iosSchedulingMode = 'auto';
    // @ts-expect-error null is not an omitted mode
    trigger.iosSchedulingMode = null;
    // @ts-expect-error this option belongs to timestamp triggers
    notifee.createTriggerNotification({}, { type: TriggerType.INTERVAL, interval: 900, iosSchedulingMode: 'native' });
  `;
  const host = ts.createCompilerHost(options);
  const readFile = host.readFile;
  host.readFile = name => (name === file ? source : readFile(name));
  const diagnostics = ts.getPreEmitDiagnostics(ts.createProgram([file], options, host));
  expect(ts.formatDiagnostics(diagnostics, host)).toBe('');
});
