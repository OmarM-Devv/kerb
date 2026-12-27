import Foundation
#if canImport(AppIntents)
import AppIntents
#endif

/// Queue of Apple Pay payments logged by the Shortcuts action while the
/// Flutter UI may not be running. Stored in UserDefaults.standard under
/// `kerb.pendingApplePay` as a JSON array of objects whose values are all
/// strings: merchant, amount (raw text from Shortcuts, e.g. "£3.40"),
/// card (omitted when not provided) and timestamp (ISO 8601, UTC).
///
/// The Dart side reads it through the `dev.omarm.kerb/applepay` method
/// channel (see AppDelegate.swift), and removes each entry once it's saved.
enum KerbApplePayQueue {
  static let defaultsKey = "kerb.pendingApplePay"
  private static let lock = NSLock()

  /// Set by AppDelegate: tells a running Kerb to log the payment now.
  static var onQueued: (() -> Void)?

  /// Appends one entry and returns what the action should say. Safe to call
  /// from any thread.
  static func append(_ entry: [String: String]) -> String {
    lock.lock()
    defer { lock.unlock() }
    var entries = readLocked()
    entries.append(entry)
    writeLocked(entries)
    // Async, so it never runs inside the lock.
    DispatchQueue.main.async { onQueued?() }
    return message(entry, entries)
  }

  // Kerb: the persisted total covers ledger entries only. Add undrained
  // payments under the same lock, so back-to-back taps see each other.
  private static let foodKey = "kerb.foodSnapshot"

  static func setSnapshot(_ snapshot: [String: Any]) {
    lock.lock()
    defer { lock.unlock() }
    UserDefaults.standard.set(snapshot, forKey: foodKey)
  }

  // normalise, isForeign, pence and weekStart must give the same answers as
  // normaliseMerchant, isForeignAmount, parseApplePayAmount and prepWeek in
  // Dart. test/kerb/shortcuts/swift_parity_test.dart checks both sides.

  private static func hit(_ s: String, _ pattern: String) -> Bool {
    s.range(of: pattern, options: .regularExpression) != nil
  }

  private static func strip(_ s: String, _ pattern: String, _ with: String = "") -> String {
    s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
  }

  static func normalise(_ merchant: String) -> String {
    var value = merchant.lowercased()
    for pattern in [#"^(sq|sumup|zettle|izettle|sp|pp|paypal|tst|ls)\s*\*\s*"#,
                    #"[^a-z0-9 ]"#, #"\b(ltd|limited|plc|uk|gb|london|store|stores|the)\b"#,
                    #"\b\d+\b"#, #"\s+"#] {
      value = strip(value, pattern, " ")
    }
    value = value.trimmingCharacters(in: .whitespaces)
    return value == "unknown merchant" ? "" : value
  }

  /// A readable amount that isn't in pounds: "€12.50", "US$5", "12 EUR".
  static func isForeign(_ raw: String) -> Bool {
    let rest = strip(strip(raw, "(?i)gbp|pounds?|sterling|£"),
                     #"[\d.,\s'’()+\-−\u200e\u200f]"#)
    return hit(raw, #"\d"#) && hit(rest, #"^(\p{L}{0,3}\p{Sc}\p{L}{0,3}|\p{L}{2,3})$"#)
  }

  /// Nil when the amount can't be read, is zero or isn't in pounds.
  static func pence(_ raw: String) -> Int? {
    if isForeign(raw) { return nil }
    var s = strip(strip(raw, "(?i)gbp|pounds?|sterling"), #"[£$€\s'()+\-−]"#)
    guard hit(s, "^[0-9.,]+$") else { return nil }
    if let dot = s.lastIndex(of: "."), let comma = s.lastIndex(of: ",") {
      // The last one is the decimal separator.
      s = dot > comma ? strip(s, ",") : strip(strip(s, #"\."#), ",", ".")
    } else if s.contains(",") {
      if hit(s, #"^\d{1,3}(,\d{3})+$"#) {
        s = strip(s, ",")
      } else if hit(s, #"^\d*,\d{1,2}$"#) {
        s = strip(s, ",", ".")
      } else {
        return nil
      }
    } else if s.contains(".") {
      if hit(s, #"^\d{1,3}(\.\d{3}){2,}$"#) {
        s = strip(s, #"\."#)
      } else if !hit(s, #"^\d*\.\d+$"#) {
        return nil
      }
    }
    guard let number = Double(s), number < 1_000_000_000 else { return nil }
    let pence = Int((number * 100).rounded())
    return pence > 0 ? pence : nil
  }

  /// Midnight starting the eating-out week that holds [now], and its date.
  /// [day] is 1 (Monday) to 7, as in Dart.
  static func weekStart(_ now: Date, day: Int) -> (date: Date, key: String)? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let today = calendar.startOfDay(for: now)
    let isoDay = (calendar.component(.weekday, from: today) + 5) % 7 + 1
    guard let start = calendar.date(byAdding: .day, value: -((isoDay - day + 7) % 7), to: today) else { return nil }
    let d = calendar.dateComponents([.year, .month, .day], from: start)
    return (start, String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!))
  }

  private static func money(_ n: Int) -> String { String(format: "£%.2f", Double(n) / 100) }

  /// What the action says about [entry], the newest of [entries].
  static func message(_ entry: [String: String], _ entries: [[String: String]],
                      now: Date = Date()) -> String {
    let merchant = entry["merchant"] ?? "", raw = entry["amount"] ?? ""
    let place = merchant.isEmpty ? "" : " at \(merchant)"
    if isForeign(raw) {
      return "\(raw)\(place) isn’t in pounds, so Kerb hasn’t logged it"
    }
    guard let price = pence(raw) else {
      return "Kerb couldn’t read the amount\(place), so it hasn’t logged it"
    }
    return nudge(merchant, price, entries, now) ?? "Logged \(money(price))\(place) in Kerb"
  }

  private static func nudge(_ merchant: String, _ price: Int, _ entries: [[String: String]],
                            _ now: Date) -> String? {
    guard let snap = UserDefaults.standard.dictionary(forKey: foodKey),
          let day = snap["day"] as? Int, (1...7).contains(day),
          let cap = snap["cap"] as? Int, let spent = snap["spent"] as? Int,
          let brands = snap["brands"] as? [String], let names = snap["names"] as? [String],
          let week = weekStart(now, day: day) else { return nil }

    // Known names that Monzo files elsewhere. Missing before this was added.
    let not = snap["not"] as? [String] ?? []
    func matches(_ key: String) -> Bool {
      if key.isEmpty || not.contains(key) { return false }
      return names.contains(key) || brands.contains(where: { " \(key) ".contains(" \($0) ") })
    }
    guard matches(normalise(merchant)) else { return nil }

    // A snapshot from an earlier week says nothing about this one.
    var total = (snap["start"] as? String) == week.key ? spent : 0
    let iso = ISO8601DateFormatter()
    var recent = [String: Date]()
    for item in entries {
      guard let time = iso.date(from: item["timestamp"] ?? ""), time >= week.date,
            let cost = pence(item["amount"] ?? "") else { continue }
      let key = normalise(item["merchant"] ?? "")
      guard matches(key) else { continue }
      let id = "\(key):\(cost)"
      if let previous = recent[id], abs(time.timeIntervalSince(previous)) <= 120 { continue }
      recent[id] = time
      total += cost
    }
    let paid = "\(money(price)) at \(merchant)."
    if total > cap {
      return "\(paid) Over your eating-out limit by \(money(total - cap)) this week. Meal prep’s waiting at home."
    }
    return "\(paid) That’s \(money(total)) of your \(money(cap)) eating-out week. \(money(cap - total)) left."
  }

  /// Every pending entry, oldest first. Nothing is removed.
  static func pending() -> [[String: String]] {
    lock.lock()
    defer { lock.unlock() }
    return readLocked()
  }

  /// Removes one entry Dart has finished with. Payments queued meanwhile stay.
  static func remove(_ entry: [String: String]) {
    lock.lock()
    defer { lock.unlock() }
    var entries = readLocked()
    guard let index = entries.firstIndex(of: entry) else { return }
    entries.remove(at: index)
    writeLocked(entries)
  }

  private static func readLocked() -> [[String: String]] {
    let defaults = UserDefaults.standard
    let data: Data?
    if let string = defaults.string(forKey: defaultsKey) {
      data = string.data(using: .utf8)
    } else {
      data = defaults.data(forKey: defaultsKey)
    }
    guard let data = data,
          let decoded = try? JSONSerialization.jsonObject(with: data),
          let array = decoded as? [Any] else {
      return []
    }
    // Keep only well-formed objects and coerce every value to a string so the
    // Dart side always receives List<Map<String, String>>.
    return array.compactMap { item -> [String: String]? in
      guard let dict = item as? [String: Any] else { return nil }
      var out: [String: String] = [:]
      for (key, value) in dict {
        if let s = value as? String {
          out[key] = s
        } else if !(value is NSNull) {
          out[key] = "\(value)"
        }
      }
      return out
    }
  }

  private static func writeLocked(_ entries: [[String: String]]) {
    guard let data = try? JSONSerialization.data(withJSONObject: entries),
          let string = String(data: data, encoding: .utf8) else {
      return
    }
    UserDefaults.standard.set(string, forKey: defaultsKey)
    // The app may be suspended again right after the intent finishes.
    UserDefaults.standard.synchronize()
    KerbWidgetChannel.applePayChanged(entries, pence: pence, normalise: normalise)
  }

  static func isoTimestamp(_ date: Date = Date()) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: date)
  }
}

#if canImport(AppIntents)

/// Shortcuts action used by a personal "Transaction" automation (Wallet /
/// Apple Pay) to record a payment without opening Kerb.
@available(iOS 16.0, *)
struct LogApplePayIntent: AppIntent {
  static var title: LocalizedStringResource = "Log Apple Pay payment"
  static var description = IntentDescription(
    "Records an Apple Pay payment in Kerb without opening the app. Kerb adds it as a transaction the next time you open it."
  )
  static var openAppWhenRun: Bool = false

  @Parameter(title: "Merchant")
  var merchant: String

  @Parameter(title: "Amount", description: "Amount as text, e.g. £3.40 or 3.40")
  var amount: String

  @Parameter(title: "Card")
  var card: String?

  static var parameterSummary: some ParameterSummary {
    Summary("Log \(\.$amount) at \(\.$merchant) in Kerb") {
      \.$card
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedAmount = amount.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedCard = card?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

    // An empty merchant is sent as it is: Kerb then matches the payment to
    // whichever merchant Monzo reports.
    var entry: [String: String] = [
      "merchant": trimmedMerchant,
      "amount": trimmedAmount,
      "timestamp": KerbApplePayQueue.isoTimestamp(),
    ]
    if !trimmedCard.isEmpty {
      entry["card"] = trimmedCard
    }
    return .result(dialog: "\(KerbApplePayQueue.append(entry))")
  }
}

@available(iOS 16.0, *)
struct KerbAppShortcuts: AppShortcutsProvider {
  @AppShortcutsBuilder
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: LogApplePayIntent(),
      phrases: [
        "Log Apple Pay payment in \(.applicationName)",
        "Log a payment in \(.applicationName)",
      ]
    )
  }
}

#endif
