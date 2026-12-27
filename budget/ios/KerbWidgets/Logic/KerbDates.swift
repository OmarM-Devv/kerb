import Foundation

/// Day strings and the few date words the widgets use.
enum KerbDates {
  static var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar
  }

  static func day(_ date: Date, _ calendar: Calendar = KerbDates.calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }

  /// Midday, so counting days between two of these is safe across BST.
  static func noon(_ day: String, _ calendar: Calendar = KerbDates.calendar) -> Date? {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
  }

  static func days(from: String, to: String, _ calendar: Calendar = KerbDates.calendar) -> Int? {
    guard let a = noon(from, calendar), let b = noon(to, calendar) else { return nil }
    return calendar.dateComponents([.day], from: a, to: b).day
  }

  static func midnight(after date: Date, _ calendar: Calendar = KerbDates.calendar) -> Date {
    calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date.addingTimeInterval(86400)
  }

  static func instant(_ text: String?) -> Date? {
    guard let text else { return nil }
    let iso = ISO8601DateFormatter()
    if let date = iso.date(from: text) { return date }
    // Dart writes "2026-12-27T10:00:00.123456Z".
    guard let dot = text.firstIndex(of: "."), text.hasSuffix("Z") else { return nil }
    return iso.date(from: text[..<dot] + "Z")
  }

  static func stamp(_ date: Date) -> String {
    ISO8601DateFormatter().string(from: date)
  }

  /// "today", "tomorrow", "Fri 1 Jan".
  static func words(_ day: String, from today: String, _ calendar: Calendar = KerbDates.calendar) -> String {
    switch days(from: today, to: day, calendar) {
    case 0?: return "today"
    case 1?: return "tomorrow"
    case nil: return ""
    default: return noon(day, calendar).map { short($0, calendar) } ?? ""
    }
  }

  static func short(_ date: Date, _ calendar: Calendar = KerbDates.calendar) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_GB")
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "EEE d MMM"
    return formatter.string(from: date)
  }
}

/// Pence as text.
enum KerbMoney {
  /// "1,234" and ".50", so the pounds can be drawn larger than the rest.
  static func parts(_ pence: Int) -> (pounds: String, pence: String) {
    let value = abs(pence)
    return (grouped(value / 100), String(format: ".%02d", value % 100))
  }

  /// "£7.50", "£1,234.00".
  static func exact(_ pence: Int) -> String {
    let p = parts(pence)
    return "\(pence < 0 ? "-" : "")£\(p.pounds)\(p.pence)"
  }

  /// "£7.50" but "£5", for buttons and limits.
  static func tidy(_ pence: Int) -> String {
    pence % 100 == 0 ? whole(pence) : exact(pence)
  }

  /// "£146", to the nearest pound.
  static func whole(_ pence: Int) -> String {
    let pounds = (abs(pence) + 50) / 100
    return "\(pence < 0 && pounds > 0 ? "-" : "")£\(grouped(pounds))"
  }

  /// At most five characters, for the round lock screen widgets. Rounds down:
  /// "safe" must never read as more than there is.
  static func tiny(_ pence: Int) -> String {
    let pounds = max(0, pence) / 100
    if pounds < 1000 { return "£\(pounds)" }
    if pounds < 10000 {
      let tenths = pounds / 100
      return tenths % 10 == 0 ? "£\(tenths / 10)k" : "£\(tenths / 10).\(tenths % 10)k"
    }
    return "£\(pounds / 1000)k"
  }

  private static func grouped(_ pounds: Int) -> String {
    var out = ""
    let digits = String(pounds)
    for (i, c) in digits.enumerated() {
      if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
      out.append(c)
    }
    return out
  }
}
