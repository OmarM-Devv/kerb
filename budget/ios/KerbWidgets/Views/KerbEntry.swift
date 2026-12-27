import SwiftUI
import WidgetKit

/// Everything any Kerb widget needs at one moment.
struct KerbEntry: TimelineEntry {
  var date: Date
  var now: KerbNow
  var categories: [KerbSnapshot.Category] = []
  var quick: KerbQuick = .idle
  var foodByMonth = true
  var idea = 0
}

/// Things only the widgets remember: what's being typed, which side of a
/// widget is showing. Kept in the extension's own settings, so they work even
/// when nothing can be shared with the app.
enum KerbMemory {
  private static let store = UserDefaults.standard
  private static let lock = NSLock()

  static func read<T: Decodable>(_ key: String) -> T? {
    store.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
  }

  static func write<T: Encodable>(_ key: String, _ value: T?) {
    store.set(value.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
  }

  static var draft: KerbDraft? {
    get { read("draft") }
    set { write("draft", newValue) }
  }

  static var added: KerbAdded? {
    get { read("added") }
    set { write("added", newValue) }
  }

  static var foodByMonth: Bool {
    get { store.object(forKey: "foodByMonth") as? Bool ?? true }
    set { store.set(newValue, forKey: "foodByMonth") }
  }

  static var idea: Int {
    get { store.integer(forKey: "idea") }
    set { store.set(newValue, forKey: "idea") }
  }

  /// Two quick taps can run at the same time.
  static func change<T>(_ work: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return work()
  }
}

/// One timeline for every widget. Entries are worked out ahead for each
/// midnight, so a new day, week, month or payday is right without the app.
struct KerbProvider: TimelineProvider {
  func placeholder(in context: Context) -> KerbEntry { KerbSample.entry() }

  func getSnapshot(in context: Context, completion: @escaping (KerbEntry) -> Void) {
    let entry = KerbProvider.entries(Date()).first ?? KerbSample.entry()
    if case .empty = entry.now, context.isPreview {
      completion(KerbSample.entry())
    } else {
      completion(entry)
    }
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<KerbEntry>) -> Void) {
    let now = Date()
    let entries = KerbProvider.entries(now)
    // Kerb reloads the widgets whenever something changes. This is only for
    // the quiet times: before the first unlock, or after two weeks unopened.
    let next = max(entries.last?.date ?? now, now.addingTimeInterval(3600))
    completion(Timeline(entries: entries, policy: .after(next)))
  }

  static func entries(_ now: Date) -> [KerbEntry] {
    let shared = KerbShared.live
    if shared.channels.isEmpty { return [KerbEntry(date: now, now: .blocked)] }
    let snapshot = shared.snapshot
    let spends = shared.spends(snapshot)
    let pending = Set(shared.pending().map(\.id))
    let (draft, added) = KerbMemory.change { (KerbMemory.draft, KerbMemory.added) }

    var moments = KerbNow.moments(from: now, snapshot: snapshot)
    for end in [draft?.live(now)?.touched, added?.live(now)?.at] {
      if let end { moments.append(end.addingTimeInterval(KerbDraft.life)) }
    }
    return moments.sorted().map { moment in
      KerbEntry(
        date: moment,
        now: KerbNow.at(moment, snapshot: snapshot, spends: spends),
        categories: snapshot?.v == KerbSnapshot.version ? snapshot?.categories ?? [] : [],
        quick: KerbQuick.at(moment, draft: draft, added: added, pending: pending),
        foodByMonth: KerbMemory.foodByMonth, idea: KerbMemory.idea)
    }
  }
}

/// Invented figures, for the widget gallery.
enum KerbSample {
  static func entry() -> KerbEntry {
    KerbEntry(date: Date(), now: .ready(day, swap: swap, staleSince: nil), categories: categories)
  }

  static let day = KerbSnapshot.Day(
    day: KerbDates.day(Date()),
    safe: KerbSnapshot.Safe(today: 1840, left: 20240, daysToPayday: 11, over: false),
    nextBill: KerbSnapshot.Bill(name: "Rent", amount: 65000, day: KerbDates.day(Date().addingTimeInterval(5 * 86400))),
    week: KerbSnapshot.Week(spent: 1250, cap: 2500, streak: 3, start: nil),
    month: KerbSnapshot.Month(spent: 6420, label: "Dec", soFarLastMonth: 8110, average: 9000),
    months: zip(["Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], [9900, 7600, 11200, 8800, 9400, 6420])
      .map { KerbSnapshot.Bar(label: $0, total: $1) })

  static let swap = KerbSnapshot.Swap(
    spent: 14530, label: "since 27 Oct", couldHaveKept: 9100, limitLabel: "at £25 a week",
    ideas: [KerbSnapshot.Idea(text: "2 return trains to Brighton", symbol: "tram.fill"),
            KerbSnapshot.Idea(text: "14% of your £1,000 goal", symbol: "target")])

  static let categories = [
    KerbSnapshot.Category(pk: "1", name: "Eating out", symbol: "fork.knife", colour: "B98040", food: true),
    KerbSnapshot.Category(pk: "2", name: "Groceries", symbol: "cart.fill", colour: "2E8A74", food: false),
    KerbSnapshot.Category(pk: "3", name: "Transport", symbol: "tram.fill", colour: "3F6FA8", food: false),
    KerbSnapshot.Category(pk: "4", name: "Shopping", symbol: "bag.fill", colour: "8A5A9E", food: false),
  ]
}
