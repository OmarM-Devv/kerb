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

  /// Appends one entry. Safe to call from any thread.
  static func append(_ entry: [String: String]) -> String? {
    lock.lock()
    defer { lock.unlock() }
    var entries = readLocked()
    entries.append(entry)
    writeLocked(entries)
    return nudge(entry, entries)
  }

  // Kerb: the persisted total covers ledger entries only. Add undrained
  // payments under the same lock, so back-to-back taps see each other.
  private static let foodKey = "kerb.foodSnapshot"

  static func setSnapshot(_ snapshot: [String: Any]) {
    lock.lock()
    defer { lock.unlock() }
    UserDefaults.standard.set(snapshot, forKey: foodKey)
  }

  private static func normalise(_ merchant: String) -> String {
    var value = merchant.lowercased()
    for pattern in [#"^(sq|sumup|zettle|izettle|sp|pp|paypal|tst|ls)\s*\*\s*"#,
                    #"[^a-z0-9 ]"#, #"\b(ltd|limited|plc|uk|gb|london|store|stores|the)\b"#,
                    #"\b\d+\b"#, #"\s+"#] {
      value = value.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
    }
    return value.trimmingCharacters(in: .whitespaces)
  }

  private static func pence(_ raw: String) -> Int? {
    var value = raw.lowercased().replacingOccurrences(of: "gbp", with: "")
      .replacingOccurrences(of: #"[\s£()+−-]"#, with: "", options: .regularExpression)
    if value.contains(",") {
      if value.range(of: #",\d{1,2}$"#, options: .regularExpression) != nil {
        value = value.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
      } else {
        value = value.replacingOccurrences(of: ",", with: "")
      }
    }
    guard let number = Double(value), number > 0, number < 100000000 else { return nil }
    return Int((number * 100).rounded())
  }

  private static func nudge(_ entry: [String: String], _ entries: [[String: String]]) -> String? {
    guard let snap = UserDefaults.standard.dictionary(forKey: foodKey),
          let day = snap["day"] as? Int, (1...7).contains(day),
          let cap = snap["cap"] as? Int, let spent = snap["spent"] as? Int,
          let brands = snap["brands"] as? [String], let names = snap["names"] as? [String],
          let merchant = entry["merchant"], let price = pence(entry["amount"] ?? "") else { return nil }

    func matches(_ key: String) -> Bool {
      if key.isEmpty { return false }
      return names.contains(key) || brands.contains(where: { " \(key) ".contains(" \($0) ") })
    }
    guard matches(normalise(merchant)) else { return nil }

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let today = calendar.startOfDay(for: Date())
    let isoDay = (calendar.component(.weekday, from: today) + 5) % 7 + 1
    guard let start = calendar.date(byAdding: .day, value: -((isoDay - day + 7) % 7), to: today) else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = calendar
    formatter.dateFormat = "yyyy-MM-dd"
    var total = (snap["start"] as? String) == formatter.string(from: start) ? spent : 0
    let iso = ISO8601DateFormatter()
    var recent = [String: Date]()
    for item in entries {
      guard let time = iso.date(from: item["timestamp"] ?? ""), time >= start,
            let cost = pence(item["amount"] ?? "") else { continue }
      let key = normalise(item["merchant"] ?? "")
      guard matches(key) else { continue }
      let id = "\(key):\(cost)"
      if let previous = recent[id], abs(time.timeIntervalSince(previous)) <= 120 { continue }
      recent[id] = time
      total += cost
    }
    func money(_ n: Int) -> String { String(format: "£%.2f", Double(n) / 100) }
    let paid = "\(money(price)) at \(merchant)."
    if total > cap {
      return "\(paid) Over your food-out limit by \(money(total - cap)) this week. Meal prep’s waiting at home."
    }
    return "\(paid) That’s \(money(total)) of your \(money(cap)) food-out week. \(money(cap - total)) left."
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
    "Records an Apple Pay payment in Kerb without opening the app. Kerb adds it as a transaction the next time it is opened."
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
    if let message = KerbApplePayQueue.append(entry) {
      return .result(dialog: "\(message)")
    }

    let place = trimmedMerchant.isEmpty ? "" : " at \(trimmedMerchant)"
    if Self.isForeign(trimmedAmount) {
      return .result(dialog: "\(trimmedAmount)\(place) isn't in pounds, so Kerb hasn't logged it")
    }
    let shownAmount = Self.displayAmount(trimmedAmount)
    return .result(dialog: "Logged \(shownAmount)\(place) in Kerb")
  }

  /// Any currency symbol other than £. Kerb leaves these to Monzo sync.
  private static func isForeign(_ raw: String) -> Bool {
    raw.unicodeScalars.contains {
      $0 != "£" && $0.properties.generalCategory == .currencySymbol
    }
  }

  /// Plain numbers ("3.4", "3.40") are shown as pounds; text that already has
  /// a currency symbol is shown as-is.
  private static func displayAmount(_ raw: String) -> String {
    if raw.isEmpty { return "a payment" }
    let normalised = raw.replacingOccurrences(of: ",", with: "")
    if let value = Double(normalised) {
      return String(format: "£%.2f", abs(value))
    }
    return raw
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
