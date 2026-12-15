import Foundation

var clock = 0.0
var timers: [DispatchWorkItem] = []
let fetches = SmokeFetches(now: { clock }, schedule: { timers.append($0) })
var results: [String: [UIBackgroundFetchResult]] = [:]
var ids: [String] = []
func listen() {
  fetches.next { id in if let id { ids.append(id) } }
}
func submit(_ name: String, after: @escaping () -> Void = {}) {
  fetches.receive(["messageId": "same", "data": ["test": name]]) { result in
    results[name, default: []].append(result)
    after()
  }
}
func check(_ value: Bool, _ label: String) {
  guard value else { print("FAIL", label); exit(1) }
  print("PASS", label)
}

submit("A") { submit("D") }
submit("B")
check(ids.isEmpty && results.isEmpty, "no early completion or unobserved event")
listen()
listen()
listen()
submit("C")
check(Set(ids).count == 3, "three distinct handles despite equal message IDs")
for (i, label) in ["A", "B", "C"].enumerated() {
  let payload = fetches.claim(ids[i])
  check((payload?["data"] as? [String: String])?["test"] == label, "FIFO " + label)
  check(fetches.claim(ids[i]) == nil, "single claim " + label)
}
listen()
fetches.finish(ids[2], .failed)
fetches.finish(ids[1], .newData)
fetches.finish(ids[1], .noData)
check(results["C"] == [.failed] && results["B"] == [.newData] && results["A"] == nil,
      "reverse order and duplicate response")
fetches.finish(ids[0], .noData)
check(ids.count == 4 && results["A"] == [.noData], "reentrant receive during settlement")
timers[0].perform()
check(results["D"] == nil, "A timeout cannot finish D")
check(fetches.claim(ids[3]) != nil, "D eligible")
clock = 26
fetches.finish(ids[3], .newData)
check(results["D"] == [.failed], "late success cannot beat queued timeout")
submit("noJS")
timers.last!.perform()
check(results["noJS"] == [.failed], "JS never launched")
listen()
submit("paused")
clock += 26
check(fetches.claim(ids.last!) == nil && results["paused"] == [.failed], "no stale start")
listen()
submit("slow")
let slow = ids.last!
check(fetches.claim(slow) != nil, "handler starts")
timers.last!.perform()
fetches.finish(slow, .newData)
check(results["slow"] == [.failed], "handler timeout and late callback")
check(results.count == 7 && results.values.allSatisfy { $0.count == 1 }, "seven terminal calls")

func profile(_ environment: String) -> Data {
  let plist = try! PropertyListSerialization.data(fromPropertyList: [
    "Entitlements": ["aps-environment": environment, "get-task-allow": true,
                     "application-identifier": "TEAM.com.test"]
  ], format: .xml, options: 0)
  return Data([0, 255]) + plist + Data([1, 0])
}
func valid(_ data: Data) -> Bool { SmokeAPNs.developmentProfile(data, bundle: "com.test") }
check(valid(profile("development")), "development")
check(!valid(profile("production")) && !valid(Data()) && !valid(profile("unknown")),
      "production and unknown fail closed")
check(!SmokeAPNs.developmentProfile(profile("development"), bundle: "other"), "foreign profile")
let first = Data([1]), second = Data([2])
let messaging = Messaging.messaging()
let registration = SmokeAPNs()
let foreign = SmokeAPNs()
messaging.apnsToken = first
foreign.register(first, development: true)
check(foreign.snapshot()["state"] as? String == "mismatch" && messaging.writes == 0,
      "same bytes with unknown first setter")
messaging.apnsToken = nil
registration.register(first, development: false)
check(messaging.writes == 0, "no setter on mismatch")
registration.register(first, development: true)
registration.register(first, development: true)
check(messaging.writes == 1 && messaging.sandbox && registration.snapshot()["state"] as? String == "sandbox",
      "first setter only and idempotent callbacks")
let previous = registration.snapshot()["generation"] as? Int
registration.register(second, development: true)
registration.register(first, development: true)
check(messaging.writes == 3 && previous != registration.snapshot()["generation"] as? Int, "ABA")
registration.fail()
check(registration.snapshot()["state"] as? String == "failed", "error invalidates proof")
registration.register(first, development: true)
check(registration.snapshot()["state"] as? String == "sandbox" && messaging.writes == 3, "recovery")
messaging.apnsToken = second
check(registration.snapshot()["state"] as? String == "mismatch", "unexpected drift")
