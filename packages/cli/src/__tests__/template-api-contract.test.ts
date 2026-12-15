/**
 * Check 1 — Template ↔ ObjC API contract lock
 *
 * Reads the real NotifeeExtensionHelper.h header and verifies the Swift
 * template uses the correct selector labels. If the ObjC API changes,
 * this test fails — forcing the template to be updated.
 */

import * as fs from 'fs';
import * as path from 'path';

const HEADER_PATH = path.resolve(
  __dirname,
  '../../../../packages/react-native/ios/RNNotifee/NotifeeExtensionHelper.h',
);
const TEMPLATE_PATH = path.resolve(__dirname, '../templates/NotificationService.swift.tmpl');

const header = fs.readFileSync(HEADER_PATH, 'utf-8');
const template = fs.readFileSync(TEMPLATE_PATH, 'utf-8');

describe('Check 1 — Template ↔ ObjC API contract', () => {
  it('ObjC header declares populateNotificationContent:withContent:withContentHandler:', () => {
    // The 3-arg method (non-deprecated)
    expect(header).toContain('populateNotificationContent:(UNNotificationRequest');
    expect(header).toContain('withContent:(UNMutableNotificationContent');
    expect(header).toContain('withContentHandler:(void (^)(UNNotificationContent');
  });

  it('Swift template calls populateNotificationContent with first arg (request)', () => {
    // First arg has no external label in Swift (bridged from ObjC method name)
    expect(template).toMatch(/populateNotificationContent\(\s*\n?\s*request/);
  });

  it('Swift template uses with: label (not withContent:)', () => {
    expect(template).toContain('with: bestAttemptContent');
    expect(template).not.toContain('withContent: bestAttemptContent');
  });

  it('Swift template uses withContentHandler: label', () => {
    expect(template).toContain('withContentHandler:');
  });

  it('Swift template imports RNNotifeeCore module', () => {
    expect(template).toContain('import RNNotifeeCore');
  });

  it('Swift template routes delivery paths through deliverOnce', () => {
    expect(template).toContain(
      'private func deliverOnce(_ content: UNNotificationContent, reason: DeliveryReason)',
    );
    expect(template).toContain('self?.deliverOnce(content, reason: .completed)');
    expect(template).toContain('deliverOnce(request.content, reason: .copyFailed)');
    expect(template).toContain('deliverOnce(bestAttemptContent, reason: .expired)');
    expect(template).not.toContain('self?.contentHandler?(content)');
    expect(template).not.toContain('contentHandler(bestAttemptContent)');
    expect(template).not.toContain('contentHandler(request.content)');
  });

  it('logs only static phases and the actual count in debug builds', () => {
    expect(template).not.toMatch(/NSLog|userInfo|identifier|title|\.url|\.body/);
    const release = template.replace(/#if DEBUG[\s\S]*?#endif/g, '');
    expect(release).not.toContain('os_log');
    expect(template).toContain(
      'os_log("[NotifyKitNSE] attachments=%{public}ld", content.attachments.count)',
    );
    expect(template.indexOf('guard let handler')).toBeLessThan(template.indexOf('switch reason'));
  });

  it('Swift template clears retained delivery state after delivery', () => {
    expect(template).toContain('private let deliveryLock = NSLock()');
    expect(template).toContain('private var didDeliver = false');
    expect(template).toMatch(/if !didDeliver \{\s+didDeliver = true/);
    expect(template).toContain('contentHandler = nil');
    expect(template).toContain('bestAttemptContent = nil');
  });

  it('ObjC header is part of RNNotifeeCore pod (public header)', () => {
    // Verify the podspec exposes this header
    const podspecPath = path.resolve(
      __dirname,
      '../../../../packages/react-native/RNNotifeeCore.podspec',
    );
    const podspec = fs.readFileSync(podspecPath, 'utf-8');
    expect(podspec).toContain('NotifeeExtensionHelper.h');
    expect(podspec).toContain('public_header_files');
  });
});
