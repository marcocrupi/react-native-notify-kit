import Foundation
import UIKit
import FirebaseMessaging
import React

// All mutations (including JS replies and expiry) run on the main queue.
// The waiter belongs to the JS consumer, never to an individual delivery.
final class SmokeFetches {
  static let shared = SmokeFetches()

  private struct Entry {
    let payload: [String: Any]
    let deadline: TimeInterval
    let wallDeadline: TimeInterval
    let timeout: DispatchWorkItem
    let completion: (UIBackgroundFetchResult) -> Void
    var claimed = false
  }

  private let now: () -> TimeInterval
  private let schedule: (DispatchWorkItem) -> Void
  private var pending: [String: Entry] = [:]
  private var ready: [String] = []
  private var waiter: ((String?) -> Void)?

  init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
       schedule: @escaping (DispatchWorkItem) -> Void = {
         DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: $0)
       }) {
    self.now = now
    self.schedule = schedule
  }

  func receive(_ payload: [String: Any], completion: @escaping (UIBackgroundFetchResult) -> Void) {
    let id = UUID().uuidString
    let timeout = DispatchWorkItem { [weak self] in self?.finish(id, .failed) }
    let wallDeadline = Date().timeIntervalSince1970 + 25
    pending[id] = Entry(payload: payload, deadline: now() + 25, wallDeadline: wallDeadline,
                        timeout: timeout, completion: completion)
    ready.append(id)
    schedule(timeout)
    drain()
  }

  func next(_ resolve: @escaping (String?) -> Void) {
    let old = waiter
    waiter = resolve
    old?(nil)
    drain()
  }

  private func drain() {
    guard !ready.isEmpty, let resolve = waiter else { return }
    waiter = nil
    resolve(ready.removeFirst())
  }

  // JS may have been suspended after next() resolved. Ask again before work.
  func claim(_ id: String) -> [String: Any]? {
    guard let entry = pending[id], !entry.claimed else { return nil }
    guard now() < entry.deadline, Date().timeIntervalSince1970 < entry.wallDeadline else {
      finish(id, .failed)
      return nil
    }
    pending[id]?.claimed = true
    var payload = entry.payload
    payload["expiresAtMs"] = entry.wallDeadline * 1000
    return payload
  }

  func finish(_ id: String, _ result: UIBackgroundFetchResult) {
    guard let entry = pending.removeValue(forKey: id) else { return }
    ready.removeAll { $0 == id }
    entry.timeout.cancel()
    let timely = now() < entry.deadline && Date().timeIntervalSince1970 < entry.wallDeadline
    entry.completion(entry.claimed && timely ? result : .failed)
  }
}

// This private fixture supports Development signing only. The controller
// separately checks codesign on the signed binary before device qualification.
final class SmokeAPNs {
  static let shared = SmokeAPNs()
  private var owned: Data?
  private var generation = 0
  private var state = "pending"

  static func developmentProfile(_ data: Data, bundle: String) -> Bool {
    guard let start = data.range(of: Data("<plist".utf8)),
          let end = data.range(of: Data("</plist>".utf8)), start.lowerBound < end.lowerBound,
          let plist = try? PropertyListSerialization.propertyList(
            from: data[start.lowerBound..<end.upperBound], options: [], format: nil
          ) as? [String: Any],
          let entitlements = plist["Entitlements"] as? [String: Any],
          let identifier = entitlements["application-identifier"] as? String,
          let separator = identifier.firstIndex(of: "."),
          identifier[identifier.index(after: separator)...] == bundle else { return false }
    return entitlements["aps-environment"] as? String == "development" &&
      entitlements["get-task-allow"] as? Bool == true
  }

  static let supported: Bool = {
    guard Bundle.main.object(forInfoDictionaryKey: "FirebaseAppDelegateProxyEnabled") as? Bool == false,
          let bundle = Bundle.main.bundleIdentifier,
          let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url) else { return false }
    return developmentProfile(data, bundle: bundle)
  }()

  func register(_ token: Data, development: Bool) {
    let messaging = Messaging.messaging()
    guard development, !token.isEmpty, messaging.apnsToken == owned else {
      generation += 1
      state = "mismatch"
      return
    }
    if token != owned {
      generation += 1
      messaging.setAPNSToken(token, type: .sandbox)
      guard messaging.apnsToken == token else {
        state = "mismatch"
        return
      }
      owned = token
    }
    state = "sandbox"
  }

  func fail() {
    generation += 1
    state = "failed"
  }

  func snapshot() -> [String: Any] {
    if state == "sandbox" && owned != Messaging.messaging().apnsToken {
      generation += 1
      state = "mismatch"
    }
    return ["state": state, "generation": generation]
  }
}

@objc(SmokeMessaging)
final class SmokeMessaging: NSObject {
  @objc static func requiresMainQueueSetup() -> Bool { false }

  @objc func next(_ resolve: @escaping RCTPromiseResolveBlock, rejecter: RCTPromiseRejectBlock) {
    DispatchQueue.main.async { SmokeFetches.shared.next { resolve($0) } }
  }

  @objc func claim(_ id: String, resolver: @escaping RCTPromiseResolveBlock,
                   rejecter: RCTPromiseRejectBlock) {
    DispatchQueue.main.async { resolver(SmokeFetches.shared.claim(id)) }
  }

  @objc func finish(_ id: String, result: String) {
    DispatchQueue.main.async {
      SmokeFetches.shared.finish(id, result == "newData" ? .newData : result == "noData" ? .noData : .failed)
    }
  }

  @objc func registration(_ resolve: @escaping RCTPromiseResolveBlock, rejecter: RCTPromiseRejectBlock) {
    DispatchQueue.main.async { resolve(SmokeAPNs.shared.snapshot()) }
  }
}
