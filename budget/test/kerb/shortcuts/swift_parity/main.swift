// Checks LogApplePayIntent.swift against cases.json, which the Dart code is
// checked against too. Compiled and run by ../swift_parity_test.dart.
import Foundation

/// The app's own needs WidgetKit.
enum KerbWidgetChannel {
  static func applePayChanged(_ entries: [[String: String]], pence: (String) -> Int?, normalise: (String) -> String) {}
}

let path = CommandLine.arguments[1]
let cases = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! [String: Any]
var failed = 0
func check(_ what: String, _ got: String, _ want: String) {
  if got != want { failed += 1; print("\(what): got \(got), want \(want)") }
}

for c in cases["amounts"] as! [[Any]] {
  let raw = c[0] as! String
  let got = KerbApplePayQueue.isForeign(raw) ? "foreign" : KerbApplePayQueue.pence(raw).map(String.init) ?? "nil"
  check("amount \(raw)", got, c[1] is NSNull ? "nil" : "\(c[1])")
}
for c in cases["merchants"] as! [[String]] {
  check("merchant \(c[0])", KerbApplePayQueue.normalise(c[0]), c[1])
}
let local = DateFormatter()
local.locale = Locale(identifier: "en_US_POSIX")
local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
for c in cases["weeks"] as! [[Any]] {
  let now = local.date(from: c[0] as! String)!
  check("week \(c[0]) \(c[1])", KerbApplePayQueue.weekStart(now, day: c[1] as! Int)!.key, c[2] as! String)
}
let iso = ISO8601DateFormatter()
for c in cases["messages"] as! [[String: Any]] {
  UserDefaults.standard.removeObject(forKey: "kerb.foodSnapshot")
  if let week = c["week"] {
    KerbApplePayQueue.setSnapshot(["start": week, "day": 7, "cap": 2500, "spent": c["spent"]!,
                                  "brands": ["greggs", "mcdonald s"], "names": ["fake cafe"],
                                  "not": ["greggs fake shop"]])
  }
  let queue = (c["queue"] as! [[String]]).map { ["merchant": $0[0], "amount": $0[1], "timestamp": $0[2]] }
  check(c["why"] as! String,
        KerbApplePayQueue.message(queue.last!, queue, now: iso.date(from: c["now"] as! String)!),
        c["says"] as! String)
}

// The queue: nothing lost, and only the finished payment removed.
UserDefaults.standard.removeObject(forKey: KerbApplePayQueue.defaultsKey)
let taps = (0..<50).map { ["merchant": "Shop \($0)", "amount": "£1.00"] }
DispatchQueue.concurrentPerform(iterations: taps.count) { _ = KerbApplePayQueue.append(taps[$0]) }
check("queued", "\(KerbApplePayQueue.pending().count)", "50")
KerbApplePayQueue.remove(taps[7])
KerbApplePayQueue.remove(taps[7])
check("left", "\(Set(KerbApplePayQueue.pending()).count)", "49")
check("removed", "\(KerbApplePayQueue.pending().contains(taps[7]))", "false")

print(failed == 0 ? "ok" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
