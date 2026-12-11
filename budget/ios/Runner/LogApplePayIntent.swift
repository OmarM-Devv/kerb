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
/// The Dart side drains it through the `dev.omarm.kerb/applepay` method
/// channel (see AppDelegate.swift).
enum KerbApplePayQueue {
  static let defaultsKey = "kerb.pendingApplePay"
  private static let lock = NSLock()

  /// Appends one entry. Safe to call from any thread.
  static func append(_ entry: [String: String]) {
    lock.lock()
    defer { lock.unlock() }
    var entries = readLocked()
    entries.append(entry)
    writeLocked(entries)
  }

  /// Returns every pending entry and clears the queue in one step.
  static func drain() -> [[String: String]] {
    lock.lock()
    defer { lock.unlock() }
    let entries = readLocked()
    UserDefaults.standard.removeObject(forKey: defaultsKey)
    UserDefaults.standard.synchronize()
    return entries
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
    let merchantName = trimmedMerchant.isEmpty ? "Unknown merchant" : trimmedMerchant

    var entry: [String: String] = [
      "merchant": merchantName,
      "amount": trimmedAmount,
      "timestamp": KerbApplePayQueue.isoTimestamp(),
    ]
    if !trimmedCard.isEmpty {
      entry["card"] = trimmedCard
    }
    KerbApplePayQueue.append(entry)

    let shownAmount = Self.displayAmount(trimmedAmount)
    return .result(dialog: "Logged \(shownAmount) at \(merchantName) in Kerb")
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
