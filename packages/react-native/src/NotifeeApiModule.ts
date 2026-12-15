/*
 * Copyright (c) 2016-present Invertase Limited
 */

import { AppRegistry, AppState, Platform } from 'react-native';
import { Module } from './types/Module';
import {
  AndroidChannel,
  AndroidChannelGroup,
  AndroidNotificationSetting,
  NativeAndroidChannel,
  NativeAndroidChannelGroup,
} from './types/NotificationAndroid';
import {
  AuthorizationStatus,
  InitialNotification,
  Notification,
  Event,
  TriggerNotification,
  DisplayedNotification,
  NotificationSettings,
} from './types/Notification';
import { PowerManagerInfo } from './types/PowerManagerInfo';
import { Trigger } from './types/Trigger';
import NotifeeNativeModule, { NativeModuleConfig } from './NotifeeNativeModule';
import {
  isAndroid,
  isArray,
  isFunction,
  isIOS,
  isNumber,
  isString,
  isUndefined,
  isWeb,
  kReactNativeNotifeeForegroundServiceHeadlessTask,
  kReactNativeNotifeeNotificationBackgroundEvent,
  kReactNativeNotifeeNotificationEvent,
  NotificationType,
} from './utils';
import validateNotification from './validators/validateNotification';
import validateTrigger from './validators/validateTrigger';
import validateAndroidChannel from './validators/validateAndroidChannel';
import validateAndroidChannelGroup from './validators/validateAndroidChannelGroup';
import {
  IOSNotificationCategory,
  IOSNotificationConfig,
  IOSNotificationPermissions,
} from './types/NotificationIOS';
import validateIOSCategory from './validators/validateIOSCategory';
import validateIOSPermissions from './validators/validateIOSPermissions';
import type { FcmConfig, FcmRemoteMessage } from './fcm/types';
import { parseFcmPayload } from './fcm/parseFcmPayload';
import { reconstructNotification } from './fcm/reconstructNotification';

let backgroundEventHandler: (event: Event) => Promise<void>;
let fcmConfig: FcmConfig = {};

let registeredForegroundServiceTask: (notification: Notification) => Promise<void>;

function cloneFcmConfig(config: FcmConfig): FcmConfig {
  return {
    ...config,
    defaultPressAction: config.defaultPressAction ? { ...config.defaultPressAction } : undefined,
    ios: config.ios ? { ...config.ios } : undefined,
  };
}

function buildFcmNotificationFromConfig(
  remoteMessage: FcmRemoteMessage,
  config: FcmConfig,
): Notification | null {
  const parsed = parseFcmPayload(remoteMessage.data);

  if (parsed === null && config.fallbackBehavior === 'ignore') {
    return null;
  }

  return reconstructNotification(parsed, remoteMessage, config);
}

if (isAndroid) {
  // Register foreground service
  AppRegistry.registerHeadlessTask(kReactNativeNotifeeForegroundServiceHeadlessTask, () => {
    if (!registeredForegroundServiceTask) {
      console.warn(
        '[notifee] no registered foreground service has been set for displaying a foreground notification.',
      );
      return (): Promise<void> => Promise.resolve();
    }

    return ({ notification }): Promise<void> => registeredForegroundServiceTask(notification);
  });
}

export default class NotifeeApiModule extends NotifeeNativeModule implements Module {
  constructor(config: NativeModuleConfig) {
    super(config);
    if (isAndroid) {
      // Register background handler
      AppRegistry.registerHeadlessTask(kReactNativeNotifeeNotificationEvent, () => {
        return (event: Event): Promise<void> => {
          if (!backgroundEventHandler) {
            console.warn(
              '[notifee] no background event handler has been set. Set a handler via the "onBackgroundEvent" method.',
            );
            return Promise.resolve();
          }
          return backgroundEventHandler(event);
        };
      });
    } else if (isIOS) {
      this.emitter.addListener(
        kReactNativeNotifeeNotificationBackgroundEvent,
        (event: Event): Promise<void> => {
          if (!backgroundEventHandler) {
            console.warn(
              '[notifee] no background event handler has been set. Set a handler via the "onBackgroundEvent" method.',
            );
            return Promise.resolve();
          }

          return backgroundEventHandler(event);
        },
      );
    }
  }

  public getTriggerNotificationIds = (): Promise<string[]> => {
    if (isAndroid || isIOS) {
      return this.native.getTriggerNotificationIds();
    }

    return Promise.resolve([]);
  };

  public getTriggerNotifications = (): Promise<TriggerNotification[]> => {
    if (isAndroid || isIOS) {
      return this.native.getTriggerNotifications() as Promise<TriggerNotification[]>;
    }

    return Promise.resolve([]);
  };

  public getDisplayedNotifications = (): Promise<DisplayedNotification[]> => {
    if (isAndroid || isIOS) {
      return this.native.getDisplayedNotifications() as Promise<DisplayedNotification[]>;
    }

    return Promise.resolve([]);
  };

  public isChannelBlocked = (channelId: string): Promise<boolean> => {
    if (!isString(channelId)) {
      throw new Error("notifee.isChannelBlocked(*) 'channelId' expected a string value.");
    }

    if (isWeb || isIOS || this.native.getConstants().ANDROID_API_LEVEL < 26) {
      return Promise.resolve(false);
    }

    return this.native.isChannelBlocked(channelId);
  };

  public isChannelCreated = (channelId: string): Promise<boolean> => {
    if (!isString(channelId)) {
      channelId;
      throw new Error("notifee.isChannelCreated(*) 'channelId' expected a string value.");
    }

    if (isWeb || isIOS || this.native.getConstants().ANDROID_API_LEVEL < 26) {
      return Promise.resolve(true);
    }

    return this.native.isChannelCreated(channelId);
  };

  public cancelAllNotifications = (notificationIds?: string[], tag?: string): Promise<void> => {
    if (isAndroid || isIOS) {
      if (notificationIds) {
        return this.native.cancelAllNotificationsWithIds(
          notificationIds,
          NotificationType.ALL,
          tag ?? null,
        );
      }
      return this.native.cancelAllNotifications();
    }

    return Promise.resolve();
  };

  public cancelDisplayedNotifications = (
    notificationIds?: string[],
    tag?: string,
  ): Promise<void> => {
    if (isAndroid || isIOS) {
      if (notificationIds) {
        if (isAndroid) {
          return this.native.cancelAllNotificationsWithIds(
            notificationIds,
            NotificationType.DISPLAYED,
            tag ?? null,
          );
        }

        return this.native.cancelDisplayedNotificationsWithIds(notificationIds);
      }

      return this.native.cancelDisplayedNotifications();
    }

    return Promise.resolve();
  };

  public cancelTriggerNotifications = (notificationIds?: string[]): Promise<void> => {
    if (isAndroid || isIOS) {
      if (notificationIds) {
        if (isAndroid) {
          return this.native.cancelAllNotificationsWithIds(
            notificationIds,
            NotificationType.TRIGGER,
            null,
          );
        }
        return this.native.cancelTriggerNotificationsWithIds(notificationIds);
      }
      return this.native.cancelTriggerNotifications();
    }

    return Promise.resolve();
  };

  public cancelNotification = (notificationId: string, tag?: string): Promise<void> => {
    if (!isString(notificationId)) {
      throw new Error("notifee.cancelNotification(*) 'notificationId' expected a string value.");
    }

    if (isAndroid) {
      return this.native.cancelAllNotificationsWithIds(
        [notificationId],
        NotificationType.ALL,
        tag ?? null,
      );
    }

    if (isIOS) {
      return this.native.cancelNotification(notificationId);
    }

    return Promise.resolve();
  };

  public cancelDisplayedNotification = (notificationId: string, tag?: string): Promise<void> => {
    if (!isString(notificationId)) {
      throw new Error(
        "notifee.cancelDisplayedNotification(*) 'notificationId' expected a string value.",
      );
    }

    if (isAndroid) {
      return this.native.cancelAllNotificationsWithIds(
        [notificationId],
        NotificationType.DISPLAYED,
        tag ?? null,
      );
    }

    if (isIOS) {
      return this.native.cancelDisplayedNotification(notificationId);
    }

    return Promise.resolve();
  };

  public cancelTriggerNotification = (notificationId: string): Promise<void> => {
    if (!isString(notificationId)) {
      throw new Error(
        "notifee.cancelTriggerNotification(*) 'notificationId' expected a string value.",
      );
    }

    if (isAndroid) {
      return this.native.cancelAllNotificationsWithIds(
        [notificationId],
        NotificationType.TRIGGER,
        null,
      );
    }

    if (isIOS) {
      return this.native.cancelTriggerNotification(notificationId);
    }

    return Promise.resolve();
  };

  public createChannel = (channel: AndroidChannel): Promise<string> => {
    let options: AndroidChannel;
    try {
      options = validateAndroidChannel(channel);
    } catch (e: any) {
      throw new Error(`notifee.createChannel(*) ${e.message}`);
    }

    if (isAndroid) {
      if (this.native.getConstants().ANDROID_API_LEVEL < 26) {
        return Promise.resolve(options.id);
      }

      return this.native.createChannel(options).then(() => {
        return options.id;
      });
    }

    return Promise.resolve('');
  };

  public createChannels = (channels: AndroidChannel[]): Promise<void> => {
    if (!isArray(channels)) {
      throw new Error("notifee.createChannels(*) 'channels' expected an array of AndroidChannel.");
    }

    const options: AndroidChannel[] = [];
    try {
      for (let i = 0; i < channels.length; i++) {
        options[i] = validateAndroidChannel(channels[i]);
      }
    } catch (e: any) {
      throw new Error(`notifee.createChannels(*) 'channels' a channel is invalid: ${e.message}`);
    }

    if (isAndroid && this.native.getConstants().ANDROID_API_LEVEL >= 26) {
      return this.native.createChannels(options);
    }

    return Promise.resolve();
  };

  public createChannelGroup = (channelGroup: AndroidChannelGroup): Promise<string> => {
    let options: AndroidChannelGroup;
    try {
      options = validateAndroidChannelGroup(channelGroup);
    } catch (e: any) {
      throw new Error(`notifee.createChannelGroup(*) ${e.message}`);
    }

    if (isAndroid) {
      if (this.native.getConstants().ANDROID_API_LEVEL < 26) {
        return Promise.resolve(options.id);
      }

      return this.native.createChannelGroup(options).then(() => {
        return options.id;
      });
    }

    return Promise.resolve('');
  };

  public createChannelGroups = (channelGroups: AndroidChannelGroup[]): Promise<void> => {
    if (!isArray(channelGroups)) {
      throw new Error(
        "notifee.createChannelGroups(*) 'channelGroups' expected an array of AndroidChannelGroup.",
      );
    }

    const options = [];
    try {
      for (let i = 0; i < channelGroups.length; i++) {
        options[i] = validateAndroidChannelGroup(channelGroups[i]);
      }
    } catch (e: any) {
      throw new Error(
        `notifee.createChannelGroups(*) 'channelGroups' a channel group is invalid: ${e.message}`,
      );
    }

    if (isAndroid && this.native.getConstants().ANDROID_API_LEVEL >= 26) {
      return this.native.createChannelGroups(options);
    }

    return Promise.resolve();
  };

  public deleteChannel = (channelId: string): Promise<void> => {
    if (!isString(channelId)) {
      throw new Error("notifee.deleteChannel(*) 'channelId' expected a string value.");
    }

    if (isAndroid && this.native.getConstants().ANDROID_API_LEVEL >= 26) {
      return this.native.deleteChannel(channelId);
    }

    return Promise.resolve();
  };

  public deleteChannelGroup = (channelGroupId: string): Promise<void> => {
    if (!isString(channelGroupId)) {
      throw new Error("notifee.deleteChannelGroup(*) 'channelGroupId' expected a string value.");
    }

    if (isAndroid && this.native.getConstants().ANDROID_API_LEVEL >= 26) {
      return this.native.deleteChannelGroup(channelGroupId);
    }

    return Promise.resolve();
  };

  public displayNotification = (notification: Notification): Promise<string> => {
    let options: Notification;
    try {
      options = validateNotification(notification);
    } catch (e: any) {
      throw new Error(`notifee.displayNotification(*) ${e.message}`);
    }

    if (isIOS || isAndroid) {
      return this.native.displayNotification(options).then((): string => {
        return options.id as string;
      });
    }

    return Promise.resolve('');
  };

  public openAlarmPermissionSettings = (): Promise<void> => {
    if (isAndroid) {
      return this.native.openAlarmPermissionSettings();
    }

    return Promise.resolve();
  };

  public createTriggerNotification = (
    notification: Notification,
    trigger: Trigger,
  ): Promise<string> => {
    let options: Notification;
    let triggerOptions: Trigger;

    try {
      options = validateNotification(notification);
    } catch (e: any) {
      throw new Error(`notifee.createTriggerNotification(*) ${e.message}`);
    }

    try {
      triggerOptions = validateTrigger(trigger);
    } catch (e: any) {
      throw new Error(`notifee.createTriggerNotification(*) ${e.message}`);
    }

    if (isIOS || isAndroid) {
      return this.native.createTriggerNotification(options, triggerOptions).then((): string => {
        return options.id as string;
      });
    }

    return Promise.resolve('');
  };

  public getChannel = (channelId: string): Promise<NativeAndroidChannel | null> => {
    if (!isString(channelId)) {
      throw new Error("notifee.getChannel(*) 'channelId' expected a string value.");
    }

    if (isAndroid && this.native.getConstants().ANDROID_API_LEVEL >= 26) {
      return this.native.getChannel(channelId) as Promise<NativeAndroidChannel | null>;
    }

    return Promise.resolve(null);
  };

  public getChannels = (): Promise<NativeAndroidChannel[]> => {
    if (isAndroid && this.native.getConstants().ANDROID_API_LEVEL >= 26) {
      return this.native.getChannels() as Promise<NativeAndroidChannel[]>;
    }

    return Promise.resolve([]);
  };

  public getChannelGroup = (channelGroupId: string): Promise<NativeAndroidChannelGroup | null> => {
    if (!isString(channelGroupId)) {
      throw new Error("notifee.getChannelGroup(*) 'channelGroupId' expected a string value.");
    }

    if (isAndroid && this.native.getConstants().ANDROID_API_LEVEL >= 26) {
      return this.native.getChannelGroup(
        channelGroupId,
      ) as Promise<NativeAndroidChannelGroup | null>;
    }

    return Promise.resolve(null);
  };

  public getChannelGroups = (): Promise<NativeAndroidChannelGroup[]> => {
    if (isAndroid && this.native.getConstants().ANDROID_API_LEVEL >= 26) {
      return this.native.getChannelGroups() as Promise<NativeAndroidChannelGroup[]>;
    }

    return Promise.resolve([]);
  };

  public getInitialNotification = (): Promise<InitialNotification | null> => {
    if (isIOS || isAndroid) {
      return this.native.getInitialNotification() as Promise<InitialNotification | null>;
    }

    return Promise.resolve(null);
  };

  public onBackgroundEvent = (observer: (event: Event) => Promise<void>): void => {
    if (!isFunction(observer)) {
      throw new Error("notifee.onBackgroundEvent(*) 'observer' expected a function.");
    }

    backgroundEventHandler = observer;
  };

  public onForegroundEvent = (observer: (event: Event) => void): (() => void) => {
    if (!isFunction(observer)) {
      throw new Error("notifee.onForegroundEvent(*) 'observer' expected a function.");
    }

    if (isAndroid || isIOS) {
      // Foreground listeners require the shared native event relay before registration returns.
      this.native;
    }

    const subscriber = this.emitter.addListener(
      kReactNativeNotifeeNotificationEvent,

      // @ts-ignore See https://github.com/facebook/react-native/pull/36462
      ({ type, detail }) => {
        observer({ type, detail });
      },
    );

    return (): void => {
      subscriber.remove();
    };
  };

  public openNotificationSettings = (channelId?: string): Promise<void> => {
    if (!isUndefined(channelId) && !isString(channelId)) {
      throw new Error("notifee.openNotificationSettings(*) 'channelId' expected a string value.");
    }

    if (isAndroid) {
      return this.native.openNotificationSettings(channelId || null);
    }

    return Promise.resolve();
  };

  public shouldShowRequestPermissionRationale = (): Promise<boolean> => {
    if (isAndroid) {
      return this.native.shouldShowRequestPermissionRationale();
    }

    return Promise.resolve(false);
  };

  public requestPermission = (
    permissions: IOSNotificationPermissions = {},
  ): Promise<NotificationSettings> => {
    if (isAndroid) {
      return (this.native.requestPermission({}) as Promise<any>).then(
        ({
          authorizationStatus,
          android,
        }: Pick<NotificationSettings, 'authorizationStatus' | 'android'>) => {
          return {
            authorizationStatus,
            android,
            ios: {
              alert: 1,
              badge: 1,
              criticalAlert: 1,
              showPreviews: 1,
              sound: 1,
              carPlay: 1,
              lockScreen: 1,
              announcement: 1,
              notificationCenter: 1,
              inAppNotificationSettings: 1,
              authorizationStatus,
            },
            web: {},
          };
        },
      );
    }

    if (isIOS) {
      let options: IOSNotificationPermissions;
      try {
        options = validateIOSPermissions(permissions);
      } catch (e: any) {
        throw new Error(`notifee.requestPermission(*) ${e.message}`);
      }

      return (this.native.requestPermission(options) as Promise<any>).then(
        ({
          authorizationStatus,
          ios,
        }: Pick<NotificationSettings, 'authorizationStatus' | 'ios'>) => {
          return {
            authorizationStatus,
            ios,
            android: {
              alarm: AndroidNotificationSetting.ENABLED,
              fullScreenIntent: AndroidNotificationSetting.ENABLED,
            },
            web: {},
          };
        },
      );
    }

    // assume web
    return Promise.resolve({
      authorizationStatus: AuthorizationStatus.NOT_DETERMINED,
      android: {
        alarm: AndroidNotificationSetting.ENABLED,
        fullScreenIntent: AndroidNotificationSetting.ENABLED,
      },
      ios: {
        alert: 1,
        badge: 1,
        criticalAlert: 1,
        showPreviews: 1,
        sound: 1,
        carPlay: 1,
        lockScreen: 1,
        announcement: 1,
        notificationCenter: 1,
        inAppNotificationSettings: 1,
        authorizationStatus: AuthorizationStatus.NOT_DETERMINED,
      },
      web: {},
    });
  };

  public registerForegroundService(runner: (notification: Notification) => Promise<void>): void {
    if (!isFunction(runner)) {
      throw new Error("notifee.registerForegroundService(_) 'runner' expected a function.");
    }

    if (isAndroid) {
      registeredForegroundServiceTask = runner;
    }

    return;
  }

  public setNotificationCategories = (categories: IOSNotificationCategory[]): Promise<void> => {
    if (!isIOS) {
      return Promise.resolve();
    }

    if (!isArray(categories)) {
      throw new Error(
        "notifee.setNotificationCategories(*) 'categories' expected an array of IOSCategory.",
      );
    }

    const options = [];
    try {
      for (let i = 0; i < categories.length; i++) {
        options[i] = validateIOSCategory(categories[i]);
      }
    } catch (e: any) {
      throw new Error(
        `notifee.setNotificationCategories(*) 'categories' a category is invalid: ${e.message}`,
      );
    }

    return this.native.setNotificationCategories(options);
  };

  public getNotificationCategories = (): Promise<IOSNotificationCategory[]> => {
    if (!isIOS) {
      return Promise.resolve([]);
    }

    return this.native.getNotificationCategories() as Promise<IOSNotificationCategory[]>;
  };

  public setNotificationConfig = (config: { ios?: IOSNotificationConfig }): Promise<void> => {
    if (!isIOS) {
      return Promise.resolve();
    }

    return this.native.setNotificationConfig(config);
  };

  public getNotificationSettings = (): Promise<NotificationSettings> => {
    if (isAndroid) {
      return (this.native.getNotificationSettings() as Promise<any>).then(
        ({
          authorizationStatus,
          android,
        }: Pick<NotificationSettings, 'authorizationStatus' | 'android'>) => {
          return {
            authorizationStatus,
            android,
            ios: {
              alert: 1,
              badge: 1,
              criticalAlert: 1,
              showPreviews: 1,
              sound: 1,
              carPlay: 1,
              lockScreen: 1,
              announcement: 1,
              notificationCenter: 1,
              inAppNotificationSettings: 1,
              authorizationStatus,
            },
            web: {},
          };
        },
      );
    }

    if (isIOS) {
      return (this.native.getNotificationSettings() as Promise<any>).then(
        ({
          authorizationStatus,
          ios,
        }: Pick<NotificationSettings, 'authorizationStatus' | 'ios'>) => {
          return {
            authorizationStatus,
            ios,
            android: {
              alarm: AndroidNotificationSetting.ENABLED,
              fullScreenIntent: AndroidNotificationSetting.ENABLED,
            },
            web: {},
          };
        },
      );
    }

    // assume web
    return Promise.resolve({
      authorizationStatus: AuthorizationStatus.NOT_DETERMINED,
      android: {
        alarm: AndroidNotificationSetting.ENABLED,
        fullScreenIntent: AndroidNotificationSetting.ENABLED,
      },
      ios: {
        alert: 1,
        badge: 1,
        criticalAlert: 1,
        showPreviews: 1,
        sound: 1,
        carPlay: 1,
        lockScreen: 1,
        announcement: 1,
        notificationCenter: 1,
        inAppNotificationSettings: 1,
        authorizationStatus: AuthorizationStatus.NOT_DETERMINED,
      },
      web: {},
    });
  };

  public getBadgeCount = (): Promise<number> => {
    if (!isIOS) {
      return Promise.resolve(0);
    }

    return this.native.getBadgeCount();
  };

  public setBadgeCount = (count: number): Promise<void> => {
    if (!isIOS) {
      return Promise.resolve();
    }

    if (!isNumber(count) || !(count >= 0 && count < 2 ** 63)) {
      throw new Error(
        "notifee.setBadgeCount(*) 'count' expected a finite number from 0 to less than 2^63.",
      );
    }

    return this.native.setBadgeCount(Math.round(count));
  };

  public incrementBadgeCount = (incrementBy?: number): Promise<void> => {
    if (!isIOS) {
      return Promise.resolve();
    }

    let value = 1;
    if (!isUndefined(incrementBy)) {
      if (!isNumber(incrementBy) || !(incrementBy >= 1 && incrementBy < 2 ** 63)) {
        throw new Error(
          "notifee.incrementBadgeCount(*) 'incrementBy' expected a finite number from 1 to less than 2^63.",
        );
      }

      value = incrementBy;
    }

    return this.native.incrementBadgeCount(Math.round(value));
  };

  public decrementBadgeCount = (decrementBy?: number): Promise<void> => {
    if (!isIOS) {
      return Promise.resolve();
    }

    let value = 1;
    if (!isUndefined(decrementBy)) {
      if (!isNumber(decrementBy) || !(decrementBy >= 1 && decrementBy < 2 ** 63)) {
        throw new Error(
          "notifee.decrementBadgeCount(*) 'decrementBy' expected a finite number from 1 to less than 2^63.",
        );
      }

      value = decrementBy;
    }

    return this.native.decrementBadgeCount(Math.round(value));
  };

  public isBatteryOptimizationEnabled = (): Promise<boolean> => {
    if (!isAndroid) {
      return Promise.resolve(false);
    }

    return this.native.isBatteryOptimizationEnabled();
  };

  public openBatteryOptimizationSettings = (): Promise<void> => {
    if (!isAndroid) {
      return Promise.resolve();
    }
    return this.native.openBatteryOptimizationSettings();
  };

  public getPowerManagerInfo = (): Promise<PowerManagerInfo> => {
    if (!isAndroid) {
      // only Android supports this, so instead we
      // return a dummy response to allow the power manager
      // flow work the same on all platforms
      return Promise.resolve({
        manufacturer: Platform.OS,
        activity: null,
      } as PowerManagerInfo);
    }

    return this.native.getPowerManagerInfo();
  };

  public openPowerManagerSettings = (): Promise<void> => {
    if (!isAndroid) {
      return Promise.resolve();
    }
    return this.native.openPowerManagerSettings();
  };

  public stopForegroundService = (): Promise<void> => {
    if (!isAndroid) {
      return Promise.resolve();
    }
    return this.native.stopForegroundService();
  };

  public prewarmForegroundService = (): Promise<void> => {
    if (!isAndroid) {
      return Promise.resolve();
    }
    return this.native.prewarmForegroundService();
  };

  public hideNotificationDrawer = (): void => {
    if (!isAndroid) {
      return;
    }
    return this.native.hideNotificationDrawer();
  };

  /**
   * Builds a Notifee notification from an FCM remote message without displaying it.
   * The returned object has not been passed through display validation.
   */
  public buildFcmNotification = (remoteMessage: FcmRemoteMessage): Notification | null => {
    if (remoteMessage == null || typeof remoteMessage !== 'object') {
      throw new Error("notifee.buildFcmNotification(*) 'remoteMessage' expected an object.");
    }

    return buildFcmNotificationFromConfig(remoteMessage, cloneFcmConfig(fcmConfig));
  };

  /**
   * Processes an FCM remote message produced by the NotifyKit server SDK and
   * displays a Notifee notification according to the embedded `notifee_options`.
   *
   * Safe to call from both `setBackgroundMessageHandler` and `onMessage`.
   */
  public handleFcmMessage = async (remoteMessage: FcmRemoteMessage): Promise<string | null> => {
    if (remoteMessage == null || typeof remoteMessage !== 'object') {
      throw new Error("notifee.handleFcmMessage(*) 'remoteMessage' expected an object.");
    }

    // Snapshot config at entry — Rule C10 (mid-flight setFcmConfig won't affect this call).
    const config = cloneFcmConfig(fcmConfig);
    const notification = buildFcmNotificationFromConfig(remoteMessage, config);

    if (notification === null) {
      return null;
    }

    // iOS background/killed no-op — Rule C3 (NSE already displayed)
    if (isIOS) {
      const state = AppState.currentState;
      if (state !== 'active') {
        return null;
      }
      // iOS foreground suppress — Rule C2 exception
      if (config.ios?.suppressForegroundBanner === true) {
        return null;
      }
    }

    // Diagnostic warnings before display
    if (!notification.title && !notification.body) {
      console.warn(
        '[react-native-notify-kit] handleFcmMessage: displaying notification with empty title and body. Check your FCM payload.',
      );
    }
    if (isAndroid && !notification.android?.channelId) {
      console.warn(
        '[react-native-notify-kit] handleFcmMessage: Android fallback path has no channelId (no payload channelId, no defaultChannelId configured). Notification may be dropped by the OS.',
      );
    }

    // Android always displays (Rule C1), iOS foreground displays (Rule C2)
    return this.displayNotification(notification);
  };

  /**
   * Configures defaults for {@link buildFcmNotification} and {@link handleFcmMessage}.
   * Call once at app startup, typically in `index.js` before `registerComponent`.
   *
   * Returns Promise for forward compatibility — a future version may persist
   * config across cold starts (AsyncStorage / MMKV), which would be async.
   * Currently resolves synchronously.
   */
  public setFcmConfig = (config: FcmConfig): Promise<void> => {
    if (config == null || typeof config !== 'object' || Array.isArray(config)) {
      const got = config === null ? 'null' : Array.isArray(config) ? 'array' : typeof config;
      throw new Error(`notifee.setFcmConfig(*) config must be a plain object. Got: ${got}`);
    }
    fcmConfig = cloneFcmConfig(config);
    return Promise.resolve();
  };
}
