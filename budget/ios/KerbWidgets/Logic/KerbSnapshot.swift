import Foundation

/// What Kerb last told the widgets: written by the app as JSON, all money in
/// pence, all days "yyyy-MM-dd" on the phone's own calendar. Read leniently:
/// a missing or odd value becomes nil, never a crash.
struct KerbSnapshot {
  static let version = 1

  struct Safe: Equatable {
    var today: Int
    var left: Int
    /// Counts today and not payday, so it is 1 on the day before payday.
    var daysToPayday: Int
    var over: Bool
    /// What the budget has left, when `left` is lower because the bank balance
    /// is. Only the budget says whether he's over it.
    var budget: Int? = nil
  }

  struct Bill: Equatable {
    var name: String
    var amount: Int
    var day: String
  }

  struct Week: Equatable {
    var spent: Int
    var cap: Int?
    var streak: Int
    /// First day of his food week, when Kerb sends it.
    var start: String?
  }

  struct Month: Equatable {
    var spent: Int
    var label: String
    var soFarLastMonth: Int?
    var average: Int?
  }

  struct Bar: Equatable {
    var label: String
    var total: Int
  }

  struct Day: Equatable {
    var day: String
    var safe: Safe?
    var nextBill: Bill?
    var week: Week?
    var month: Month?
    var months: [Bar]
  }

  struct Idea: Equatable {
    var text: String
    var symbol: String
  }

  struct Swap: Equatable {
    var spent: Int
    var label: String
    var couldHaveKept: Int?
    var limitLabel: String?
    var ideas: [Idea]
  }

  struct Category: Equatable {
    var pk: String
    var name: String
    var symbol: String
    var colour: String?
    var food: Bool
  }

  var v: Int
  var generatedAt: Date
  var days: [Day]
  var swap: Swap?
  var categories: [Category]
  /// Cash taken out of a machine and not logged yet: already counted as spent.
  var cashOut: Int

  init(v: Int = KerbSnapshot.version, generatedAt: Date, days: [Day], swap: Swap? = nil, categories: [Category] = [],
       cashOut: Int = 0) {
    self.v = v
    self.generatedAt = generatedAt
    self.days = days
    self.swap = swap
    self.categories = categories
    self.cashOut = cashOut
  }

  init?(json: Data) {
    guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
          let v = int(root["v"]) else { return nil }
    self.v = v
    generatedAt = KerbDates.instant(root["generatedAt"] as? String) ?? .distantPast
    days = objects(root["days"]).compactMap(KerbSnapshot.day)
    swap = KerbSnapshot.swap(root["swap"])
    let quick = root["quick"] as? [String: Any]
    cashOut = max(0, int(quick?["cashOut"]) ?? 0)
    categories = objects(quick?["categories"]).compactMap { c in
      guard let pk = c["pk"] as? String, let name = c["name"] as? String else { return nil }
      return Category(pk: pk, name: name, symbol: c["symbol"] as? String ?? "tag.fill",
                      colour: c["colour"] as? String, food: c["food"] as? Bool ?? false)
    }
  }

  private static func day(_ d: [String: Any]) -> Day? {
    guard let day = d["day"] as? String else { return nil }
    var out = Day(day: day, safe: nil, nextBill: nil, week: nil, month: nil, months: [])
    if let s = d["safe"] as? [String: Any], let today = int(s["today"]) {
      let left = int(s["left"]) ?? today
      out.safe = Safe(today: today, left: left, daysToPayday: max(1, int(s["daysToPayday"]) ?? 1),
                      over: s["over"] as? Bool ?? (left < 0), budget: int(s["budget"]))
    }
    if let b = d["nextBill"] as? [String: Any], let name = b["name"] as? String,
       let amount = int(b["amount"]), let due = b["day"] as? String {
      out.nextBill = Bill(name: name, amount: amount, day: due)
    }
    if let w = d["week"] as? [String: Any], let spent = int(w["spent"]) {
      out.week = Week(spent: spent, cap: int(w["cap"]), streak: int(w["streak"]) ?? 0, start: w["start"] as? String)
    }
    if let m = d["month"] as? [String: Any], let spent = int(m["spent"]) {
      out.month = Month(spent: spent, label: m["label"] as? String ?? "", soFarLastMonth: int(m["soFarLastMonth"]),
                        average: int(m["average"]))
    }
    out.months = objects(d["months"]).compactMap { b in
      guard let label = b["label"] as? String, let total = int(b["total"]) else { return nil }
      return Bar(label: label, total: total)
    }
    return out
  }

  private static func swap(_ any: Any?) -> Swap? {
    guard let s = any as? [String: Any], let spent = int(s["spent"]) else { return nil }
    return Swap(
      spent: spent, label: s["label"] as? String ?? "in 2 months", couldHaveKept: int(s["couldHaveKept"]),
      limitLabel: s["limitLabel"] as? String,
      ideas: objects(s["ideas"]).compactMap { i in
        guard let text = i["text"] as? String, !text.isEmpty else { return nil }
        return Idea(text: text, symbol: i["symbol"] as? String ?? "sparkles")
      })
  }
}

private func int(_ any: Any?) -> Int? {
  guard let number = any as? NSNumber else { return nil }
  let value = number.doubleValue
  return value.isFinite && abs(value) < 1e15 ? Int(value.rounded()) : nil
}

private func objects(_ any: Any?) -> [[String: Any]] {
  (any as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
}

/// A payment the widgets know about before Kerb has saved it: added on the
/// widget, or an Apple Pay tap logged while Kerb was closed.
struct KerbSpend: Equatable {
  var amount: Int
  var at: Date
  var food: Bool
  /// The part already off safe to spend: cash from a withdrawal Kerb counted.
  var counted = 0
}

/// A purchase added on the widget, waiting for Kerb to save it.
struct KerbAction: Equatable {
  var id: String
  var amount: Int
  var categoryPk: String
  var at: Date

  var json: String {
    let object: [String: Any] = [
      "id": id, "type": "spend", "amount": amount, "categoryPk": categoryPk, "at": KerbDates.stamp(at),
    ]
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    return String(decoding: data, as: UTF8.self)
  }

  init(id: String, amount: Int, categoryPk: String, at: Date) {
    self.id = id
    self.amount = amount
    self.categoryPk = categoryPk
    self.at = at
  }

  init?(json: Data) {
    guard let a = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
          let id = a["id"] as? String, a["type"] as? String == "spend",
          let amount = int(a["amount"]), amount > 0,
          let pk = a["categoryPk"] as? String, let at = KerbDates.instant(a["at"] as? String) else { return nil }
    self.init(id: id, amount: amount, categoryPk: pk, at: at)
  }
}

/// Apple Pay taps Kerb hasn't saved yet, as the app writes them.
enum KerbTaps {
  static func encode(_ spends: [KerbSpend]) -> Data {
    let list: [[String: Any]] = spends.map {
      ["amount": $0.amount, "at": KerbDates.stamp($0.at), "food": $0.food]
    }
    return (try? JSONSerialization.data(withJSONObject: list, options: [.sortedKeys])) ?? Data("[]".utf8)
  }

  static func decode(_ data: Data?) -> [KerbSpend] {
    guard let data else { return [] }
    return objects(try? JSONSerialization.jsonObject(with: data)).compactMap { t in
      guard let amount = int(t["amount"]), let at = KerbDates.instant(t["at"] as? String) else { return nil }
      return KerbSpend(amount: amount, at: at, food: t["food"] as? Bool ?? false)
    }
  }
}
