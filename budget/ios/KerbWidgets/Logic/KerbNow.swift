import Foundation

/// What a widget shows at one moment: the snapshot's entry for that day, with
/// the payments Kerb hasn't saved yet already taken off.
enum KerbNow: Equatable {
  case ready(KerbSnapshot.Day, swap: KerbSnapshot.Swap?, staleSince: Date?)
  /// Nothing saved yet.
  case empty
  /// The app and the widgets were signed so that they can't share anything.
  case blocked
  /// Kerb hasn't been opened for so long that no entry covers today, or the
  /// app and the widget are from different versions.
  case outdated

  static func at(_ now: Date, snapshot: KerbSnapshot?, spends: [KerbSpend],
                 calendar: Calendar = KerbDates.calendar) -> KerbNow {
    guard let snapshot else { return .empty }
    guard snapshot.v == KerbSnapshot.version else { return .outdated }
    guard let first = snapshot.days.first, let last = snapshot.days.last else { return .empty }
    let today = KerbDates.day(now, calendar)
    // A phone taken west can be a day behind the snapshot: its first day is
    // still the closest thing to the truth.
    let entry = today < first.day ? first : snapshot.days.first { $0.day == today }
    guard var day = entry else { return today > last.day ? .outdated : .empty }

    var swap = snapshot.swap
    // Oldest first: earlier days' spending is spread before today's comes off.
    for spend in spends.sorted(by: { $0.at < $1.at }) {
      let spent = min(KerbDates.day(spend.at, calendar), day.day)
      take(spend, on: spent, from: &day, snapshot: snapshot, calendar)
      if spend.food, let s = swap {
        swap?.spent = s.spent + spend.amount
        if let kept = s.couldHaveKept, kept > 0 { swap?.couldHaveKept = kept + spend.amount }
      }
    }
    if var safe = day.safe {
      safe.left = safe.over ? safe.budget ?? safe.left : max(0, safe.left)
      day.safe = safe
    }
    let old = now.timeIntervalSince(snapshot.generatedAt) > 24 * 3600
    return .ready(day, swap: swap, staleSince: old ? snapshot.generatedAt : nil)
  }

  private static func take(_ spend: KerbSpend, on spent: String, from day: inout KerbSnapshot.Day,
                           snapshot: KerbSnapshot, _ calendar: Calendar) {
    // Once over, Kerb sends nothing left and not by how much.
    if var safe = day.safe, !(safe.over && safe.left == 0), samePayPeriod(spent, day.day, snapshot, calendar) {
      let cost = spend.amount - spend.counted
      let budget = (safe.budget ?? safe.left) - cost
      safe.left -= cost
      if safe.budget != nil { safe.budget = budget }
      // As the app works it out, so the figure stays put when Kerb is next
      // opened: today's spending comes off today, earlier spending is spread.
      let spread = max(0, safe.left) / safe.daysToPayday
      let days = safe.daysToPayday
      let share = spent == day.day ? cost : (cost + days - 1) / days
      safe.today = max(0, min(spread, safe.today - share))
      safe.over = safe.over || budget < 0
      day.safe = safe
    }
    guard spend.food else { return }
    if let week = day.week, spent >= week.start ?? day.day { day.week?.spent += spend.amount }
    let month = day.day.prefix(7)
    if spent.hasPrefix(month) {
      day.month?.spent += spend.amount
      if !day.months.isEmpty { day.months[day.months.count - 1].total += spend.amount }
    } else if day.months.count > 1, let from = KerbDates.noon(String(month) + "-01", calendar),
              let before = calendar.date(byAdding: .day, value: -1, to: from),
              KerbDates.day(before, calendar).hasPrefix(spent.prefix(7)) {
      day.months[day.months.count - 2].total += spend.amount
    }
  }

  /// Whether payday hasn't come between the payment and today.
  private static func samePayPeriod(_ spent: String, _ today: String, _ snapshot: KerbSnapshot,
                                    _ calendar: Calendar) -> Bool {
    if spent == today { return true }
    guard let then = snapshot.days.last(where: { $0.day <= spent }) ?? snapshot.days.first,
          let safe = then.safe, let gap = KerbDates.days(from: then.day, to: today, calendar) else { return false }
    return gap < safe.daysToPayday
  }

  /// When the timeline has to change by itself: now, then every midnight the
  /// snapshot covers, then once more to own up to being out of date.
  static func moments(from now: Date, snapshot: KerbSnapshot?,
                      calendar: Calendar = KerbDates.calendar) -> [Date] {
    var out = [now]
    guard let last = snapshot?.days.last?.day else { return out }
    while out.count < 16, KerbDates.day(out[out.count - 1], calendar) <= last {
      out.append(KerbDates.midnight(after: out[out.count - 1], calendar))
    }
    return out
  }
}

/// How this month's food out compares with earlier months, in words.
enum KerbCompare {
  static func month(_ month: KerbSnapshot.Month) -> String? {
    if let last = month.soFarLastMonth {
      return words(month.spent - last, "than by now last month", "Same as by now last month")
    }
    guard let average = month.average, average > 0 else { return nil }
    return "Usually \(KerbMoney.whole(average)) a month"
  }

  private static func words(_ gap: Int, _ than: String, _ same: String) -> String {
    let pounds = KerbMoney.whole(abs(gap))
    if pounds == "£0" { return same }
    return "\(pounds) \(gap < 0 ? "less" : "more") \(than)"
  }

  static func streak(_ weeks: Int) -> String? {
    weeks > 1 ? "\(weeks) weeks in a row under" : nil
  }
}
