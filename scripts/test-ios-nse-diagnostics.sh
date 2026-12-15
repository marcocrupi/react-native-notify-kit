#!/usr/bin/env bash
# Run the generated service against controlled callbacks. Intercept the log
# arguments before OS redaction so a private interpolation cannot hide a leak.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation

var messages = [String]()
func NSLog(_ format: String, _ value: String) { messages.append(value) }
func os_log(_ format: StaticString, _ args: CVarArg...) {
  messages.append(String(format: format.description.replacingOccurrences(of: "%{public}", with: "%"),
                         arguments: args))
}

class UNNotificationContent {
  var title = "PRIVATE_TITLE"
  var attachments = [(identifier: "PRIVATE_ID", index: 0)]
  var userInfo: [AnyHashable: Any] = [
    "gcm.message_id": "PRIVATE_FCM",
    "notifee_options": #"{"ios":{"attachments":[{"url":"PRIVATE_URL"}]}}"#
  ]
  var copyFails = false
  func mutableCopy() -> Any { copyFails ? NSNull() : self }
}
typealias UNMutableNotificationContent = UNNotificationContent
class UNNotificationRequest {
  let identifier = "PRIVATE_REQUEST"
  let content = UNNotificationContent()
}
class UNNotificationServiceExtension {
  func didReceive(_ request: UNNotificationRequest,
                  withContentHandler handler: @escaping (UNNotificationContent) -> Void) {}
  func serviceExtensionTimeWillExpire() {}
}
enum NotifeeExtensionHelper {
  static var callback: ((UNNotificationContent) -> Void)?
  static func populateNotificationContent(_ request: UNNotificationRequest,
                                          with content: UNNotificationContent,
                                          withContentHandler handler: @escaping (UNNotificationContent) -> Void) {
    callback = handler
  }
}
SWIFT
sed '/^import /d' "${1:-packages/cli/src/templates/NotificationService.swift.tmpl}" >> "$tmp/main.swift"
cat >> "$tmp/main.swift" <<'SWIFT'

for outcome in ["success", "expiry", "copy"] {
  let service = NotificationService()
  let request = UNNotificationRequest()
  request.content.copyFails = outcome == "copy"
  NotifeeExtensionHelper.callback = nil
  messages.removeAll()
  var count = 0
  service.didReceive(request) { _ in count += 1 }
  if outcome == "expiry" { service.serviceExtensionTimeWillExpire() }
  NotifeeExtensionHelper.callback?(request.content)
  NotifeeExtensionHelper.callback?(request.content)
  service.serviceExtensionTimeWillExpire()
  print(outcome, count, messages)
  guard count == 1 else { exit(2) }
  #if DEBUG
  let reason = outcome == "copy" ? "mutableCopy failed" :
               outcome == "expiry" ? "serviceExtensionTimeWillExpire" : "contentHandler"
  let expected = ["[NotifyKitNSE] didReceive", "[NotifyKitNSE] " + reason,
                  "[NotifyKitNSE] attachments=1"]
  #else
  let expected = [String]()
  #endif
  guard messages == expected else { exit(1) }
}
SWIFT
swift -D DEBUG "$tmp/main.swift"
swift "$tmp/main.swift"
