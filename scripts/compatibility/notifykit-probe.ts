import notifyKit, { type Notification } from 'react-native-notify-kit';

export function displayCompatibilityNotification(notification: Notification): Promise<string> {
  return notifyKit.displayNotification(notification);
}
