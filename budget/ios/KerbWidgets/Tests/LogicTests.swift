import Foundation

// Run by the "Widgets" workflow with swiftc, without Flutter or Xcode:
//   swiftc Logic/*.swift Shared/KerbShared.swift Tests/LogicTests.swift -o t && ./t

@main
struct LogicTests {
  static var failures = 0
  static var checks = 0

  static func expect<T: Equatable>(_ got: T, _ want: T, _ what: String, line: Int = #line) {
    checks += 1
    if got == want { return }
    failures += 1
    print("FAIL line \(line): \(what)\n  got  \(got)\n  want \(want)")
  }

  static var london: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/London")!
    return c
  }

  static func at(_ text: String) -> Date {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = london.timeZone
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.date(from: text)!
  }

  /// Fourteen days from [first]; payday on [payday], weeks from Monday.
  static func snapshot(_ first: String, payday: String, left: Int = 20000, weekStart: Bool = true) -> KerbSnapshot {
    var days = [KerbSnapshot.Day]()
    for i in 0..<14 {
      let date = london.date(byAdding: .day, value: i, to: KerbDates.noon(first, london)!)!
      let day = KerbDates.day(date, london)
      let gap = KerbDates.days(from: day, to: payday, london)!
      let n = gap > 0 ? gap : gap + 31
      let weekday = (london.component(.weekday, from: date) + 5) % 7
      let start = KerbDates.day(london.date(byAdding: .day, value: -weekday, to: date)!, london)
      days.append(KerbSnapshot.Day(
        day: day,
        safe: KerbSnapshot.Safe(today: left / n, left: left, daysToPayday: n, over: false),
        nextBill: nil,
        week: KerbSnapshot.Week(spent: 500, cap: 2500, streak: 2, start: weekStart ? start : nil),
        month: KerbSnapshot.Month(spent: 1000, label: "M", soFarLastMonth: nil, average: nil),
        months: [KerbSnapshot.Bar(label: "L", total: 9000), KerbSnapshot.Bar(label: "M", total: 1000)]))
    }
    return KerbSnapshot(
      generatedAt: at("\(first) 10:00"), days: days,
      swap: KerbSnapshot.Swap(spent: 14000, label: "since", couldHaveKept: 9000, limitLabel: nil, ideas: []),
      categories: [KerbSnapshot.Category(pk: "3", name: "Eating out", symbol: "fork.knife", colour: nil, food: true)])
  }

  static func ready(_ now: String, _ s: KerbSnapshot?, _ spends: [KerbSpend] = []) -> (KerbSnapshot.Day, KerbSnapshot.Swap?, Date?)? {
    if case .ready(let day, let swap, let stale) = KerbNow.at(at(now), snapshot: s, spends: spends, calendar: london) {
      return (day, swap, stale)
    }
    return nil
  }

  static func main() {
    parsing()
    days()
    spends()
    words()
    drafts()
    sharing()
    profile()
    print("\(checks) checks, \(failures) failed")
    exit(failures == 0 ? 0 : 1)
  }

  static func parsing() {
    let json = """
    {"v":1,"generatedAt":"2026-12-27T10:00:00.123456Z","future":{"x":[1]},
     "days":[{"day":"2026-12-27","safe":{"today":1840,"left":20240,"daysToPayday":11,"over":false},
       "nextBill":{"name":"Rent","amount":65000,"day":"2027-01-01"},
       "week":{"spent":1250,"cap":2500,"streak":3},
       "month":{"spent":6420,"label":"Dec","soFarLastMonth":8110,"average":9000},
       "months":[{"label":"Nov","total":9900},{"label":"Dec","total":6420},{"nope":1}]},
      {"day":"2026-12-28","safe":null,"nextBill":null,"week":null,"month":null},
      {"safe":1}],
     "swap":{"spent":14530,"label":"since 27 Oct","couldHaveKept":9100,"limitLabel":"at £25 a week",
       "ideas":[{"text":"A thing","symbol":"target"},{"text":""}]},
     "quick":{"cashOut":2000,"categories":[{"pk":"3","name":"Eating out","symbol":"fork.knife","colour":"B98040","food":true},{"pk":"9"}]}}
    """
    let s = KerbSnapshot(json: Data(json.utf8))
    expect(s?.days.count, 2, "days without a date are left out")
    expect(s?.days.first?.safe, KerbSnapshot.Safe(today: 1840, left: 20240, daysToPayday: 11, over: false), "safe")
    expect(s?.days.first?.nextBill?.amount, 65000, "bill")
    expect(s?.days.first?.week, KerbSnapshot.Week(spent: 1250, cap: 2500, streak: 3, start: nil), "week")
    expect(s?.days.first?.months.count, 2, "bars")
    expect(s?.days.last?.safe, nil, "null stays unknown")
    expect(s?.swap?.ideas.count, 1, "empty ideas are left out")
    expect(s?.categories.map(\.pk), ["3"], "categories")
    expect(s?.categories.first?.food, true, "food flag")
    expect(s?.cashOut, 2000, "cash out")
    expect(s?.generatedAt.timeIntervalSince1970, 1798365600, "Dart's fractional seconds")
    expect(KerbSnapshot(json: Data("{}".utf8)) == nil, true, "no version")
    expect(KerbSnapshot(json: Data("nonsense".utf8)) == nil, true, "nonsense")
    expect(KerbSnapshot(json: Data("{\"v\":1}".utf8))?.days.count, 0, "bare version")
    let old = KerbSnapshot(json: Data("{\"v\":2,\"days\":[{\"day\":\"2026-12-27\"}]}".utf8))
    expect(KerbNow.at(at("2026-12-27 12:00"), snapshot: old, spends: [], calendar: london), .outdated, "newer version")
  }

  static func days() {
    let s = snapshot("2026-12-27", payday: "2026-12-31")
    expect(KerbNow.at(at("2026-12-27 12:00"), snapshot: nil, spends: [], calendar: london), .empty, "nothing saved")
    expect(ready("2026-12-27 23:59", s)?.0.day, "2026-12-27", "last minute of today")
    expect(ready("2026-12-28 00:00", s)?.0.day, "2026-12-28", "midnight moves on")
    expect(ready("2026-12-31 08:00", s)?.0.safe?.daysToPayday, 31, "payday starts a new period")
    expect(ready("2027-01-09 08:00", s)?.0.day, "2027-01-09", "last day covered")
    expect(KerbNow.at(at("2027-01-10 00:00"), snapshot: s, spends: [], calendar: london), .outdated, "past the last day")
    expect(ready("2026-12-26 22:00", s)?.0.day, "2026-12-27", "flown west")
    expect(ready("2026-12-28 09:00", s)?.2 == nil, true, "23 hours isn't stale")
    expect(ready("2026-12-28 10:01", s)?.2 == nil, false, "over a day is")

    // The clocks go back on 25 October 2026 and forward on 28 March 2027.
    let autumn = KerbNow.moments(from: at("2026-10-24 12:00"), snapshot: snapshot("2026-10-24", payday: "2026-10-31"), calendar: london)
    expect(autumn.count, 15, "now, then a midnight after each of 14 days")
    expect(autumn[1], at("2026-10-25 00:00"), "first midnight")
    expect(autumn[2], at("2026-10-26 00:00"), "25-hour day")
    expect(autumn[14], at("2026-11-07 00:00"), "the end")
    expect(KerbNow.moments(from: at("2027-03-27 12:00"), snapshot: snapshot("2027-03-27", payday: "2027-03-31"), calendar: london)[2],
           at("2027-03-29 00:00"), "23-hour day")
    expect(KerbNow.moments(from: at("2026-12-27 12:00"), snapshot: nil, calendar: london).count, 1, "nothing to wait for")
  }

  static func spends() {
    let s = snapshot("2026-12-27", payday: "2026-12-31") // Sunday; 4 days left, £50 a day
    func spend(_ amount: Int, _ when: String, food: Bool = false) -> KerbSpend {
      KerbSpend(amount: amount, at: at(when), food: food)
    }
    let today = ready("2026-12-27 13:00", s, [spend(750, "2026-12-27 12:00", food: true)])
    expect(today?.0.safe?.today, 4250, "£50 less today's £7.50")
    expect(today?.0.safe?.left, 19250, "off what's left")
    expect(today?.0.week?.spent, 1250, "food week")
    expect(today?.0.month?.spent, 1750, "food month")
    expect(today?.0.months.last?.total, 1750, "this month's bar")
    expect(today?.1?.spent, 14750, "swap")
    expect(today?.1?.couldHaveKept, 9750, "kept")

    let other = ready("2026-12-27 13:00", s, [spend(750, "2026-12-27 12:00")])
    expect(other?.0.week?.spent, 500, "not food")
    expect(other?.0.safe?.left, 19250, "still money")

    let next = ready("2026-12-28 09:00", s, [spend(600, "2026-12-27 23:59", food: true)])
    expect(next?.0.safe?.left, 19400, "yesterday's payment still counts")
    expect(next?.0.safe?.today, 6466, "over the 3 days left")
    expect(next?.0.week?.spent, 500, "a new week starts clean")
    expect(next?.0.month?.spent, 1600, "same month")

    let paid = ready("2026-12-31 09:00", s, [spend(600, "2026-12-30 12:00", food: true)])
    expect(paid?.0.safe?.left, 20000, "before payday, so last period's money")
    expect(paid?.0.week?.spent, 1100, "same week")
    let january = ready("2027-01-01 09:00", s, [spend(600, "2026-12-31 12:00", food: true)])
    expect(january?.0.safe?.left, 19400, "since payday")
    expect(january?.0.month?.spent, 1000, "last month's payment")
    expect(january?.0.months.map(\.total), [9600, 1000], "goes on last month's bar")

    let over = ready("2026-12-27 13:00", s, [spend(21000, "2026-12-27 12:00")])
    expect(over?.0.safe?.over, true, "over")
    expect(over?.0.safe?.left, -1000, "by £10")
    expect(over?.0.safe?.today, 0, "nothing for today")
    var broke = s
    broke.days[0].safe = KerbSnapshot.Safe(today: 0, left: 0, daysToPayday: 4, over: true)
    expect(ready("2026-12-27 13:00", broke, [spend(100, "2026-12-27 12:00")])?.0.safe?.left, 0, "over by an unknown amount")
    // Yesterday's is spread over what's left before today's comes off today.
    let both = [spend(1000, "2026-12-28 08:00"), spend(600, "2026-12-27 20:00")]
    for order in [both, both.reversed()] {
      expect(ready("2026-12-28 09:00", s, order)?.0.safe?.today, 5466, "£194 over 3 days, less £10")
    }
    // A low bank balance isn't going over the budget.
    var low = s
    low.days[0].safe = KerbSnapshot.Safe(today: 500, left: 2000, daysToPayday: 4, over: false, budget: 40000)
    let short = ready("2026-12-27 13:00", low, [spend(3000, "2026-12-27 12:00")])
    expect(short?.0.safe?.over, false, "£370 of the budget is left")
    expect(short?.0.safe?.left, 0, "but no money")
    var cash = spend(1000, "2026-12-27 12:00", food: true)
    cash.counted = 800
    let withdrawn = ready("2026-12-27 13:00", s, [cash])
    expect(withdrawn?.0.safe?.left, 19800, "cash from a withdrawal is already off")
    expect(withdrawn?.0.week?.spent, 1500, "but is all food")

    let plain = snapshot("2026-12-28", payday: "2027-01-31", weekStart: false)
    expect(ready("2026-12-29 09:00", plain, [spend(600, "2026-12-28 12:00", food: true)])?.0.week?.spent, 500,
           "without a week start only today's payments are certain")
    expect(ready("2026-12-29 09:00", plain, [spend(600, "2026-12-29 08:00", food: true)])?.0.week?.spent, 1100, "today's")
  }

  static func words() {
    expect(KerbMoney.exact(1840), "£18.40", "exact")
    expect(KerbMoney.exact(123456789), "£1,234,567.89", "big")
    expect(KerbMoney.exact(-5), "-£0.05", "minus")
    expect(KerbMoney.tidy(500), "£5", "tidy")
    expect(KerbMoney.tidy(750), "£7.50", "tidy with pence")
    expect(KerbMoney.whole(14550), "£146", "nearest")
    expect(KerbMoney.whole(-49), "£0", "no minus nought")
    expect(KerbMoney.tiny(1899), "£18", "rounds down")
    expect(KerbMoney.tiny(-100), "£0", "never minus")
    expect(KerbMoney.tiny(129900), "£1.2k", "thousands")
    expect(KerbMoney.tiny(200000), "£2k", "even thousands")
    expect(KerbMoney.tiny(1234500), "£12k", "many thousands")
    expect(KerbDates.words("2027-01-01", from: "2026-12-27", london), "Fri 1 Jan", "date")
    expect(KerbDates.words("2026-12-28", from: "2026-12-27", london), "tomorrow", "tomorrow")
    func month(_ spent: Int, _ last: Int?, _ average: Int?) -> String? {
      KerbCompare.month(KerbSnapshot.Month(spent: spent, label: "Dec", soFarLastMonth: last, average: average))
    }
    expect(month(6420, 8110, 9000), "£17 less than by now last month", "less")
    expect(month(8110, 6420, nil), "£17 more than by now last month", "more")
    expect(month(8110, 8120, nil), "Same as by now last month", "same")
    expect(month(8110, nil, 9000), "Usually £90 a month", "average")
    expect(month(8110, nil, nil), nil, "nothing to compare")
  }

  static func drafts() {
    let now = at("2026-12-27 12:00")
    var draft = KerbDraft.adding(500, to: nil, now: now)
    let id = draft.id
    draft = KerbDraft.adding(200, to: draft, now: now.addingTimeInterval(200))
    draft = KerbDraft.adding(50, to: draft, now: now.addingTimeInterval(400))
    expect(draft.amount, 750, "taps add up")
    expect(draft.id, id, "one purchase")
    expect(draft.live(now.addingTimeInterval(699)) == nil, false, "still there")
    expect(draft.live(now.addingTimeInterval(700)) == nil, true, "gone after 5 minutes")
    let fresh = KerbDraft.adding(100, to: draft, now: now.addingTimeInterval(700))
    expect(fresh.amount, 100, "an old draft doesn't come back")
    expect(fresh.id == id, false, "and is a new purchase")
    expect(KerbDraft.adding(1000, to: KerbDraft(id: "a", amount: 99_500, touched: now), now: now).amount, 99_999, "a limit")
    let added = KerbAdded(id: "a", amount: 750, name: "Eating out", at: now)
    expect(KerbQuick.at(now, draft: nil, added: added, pending: ["a"]), .added(added, canUndo: true), "undo")
    expect(KerbQuick.at(now, draft: nil, added: added, pending: []), .added(added, canUndo: false), "Kerb has it")
    expect(KerbQuick.at(now, draft: fresh, added: added, pending: ["a"]), .added(added, canUndo: true), "a draft from the future is ignored") // see below
    expect(KerbQuick.at(now.addingTimeInterval(700), draft: fresh, added: added, pending: ["a"]), .typing(fresh), "typing wins")
    expect(KerbQuick.at(now.addingTimeInterval(300), draft: nil, added: added, pending: ["a"]), .idle, "then quiet")
  }

  static func sharing() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("kerb-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let group = KerbFolder(root.appendingPathComponent("group"))!
    let keychain = KerbFolder(root.appendingPathComponent("keychain"))!
    let app = KerbShared(channels: [group, keychain])
    func json(_ at: String, _ spent: Int) -> String {
      "{\"v\":1,\"generatedAt\":\"\(at)\",\"days\":[{\"day\":\"2026-12-27\",\"week\":{\"spent\":\(spent)}}],"
        + "\"quick\":{\"cashOut\":800,\"categories\":[{\"pk\":\"3\",\"name\":\"Eating out\",\"food\":true}]}}"
    }
    expect(KerbShared(channels: []).status, "none", "nothing shared")
    expect(KerbShared(channels: []).add(KerbAction(id: "a", amount: 1, categoryPk: "3", at: Date())), false, "can't claim to have saved")
    expect(app.status, "group", "status")
    expect(app.save(snapshot: json("2026-12-27T10:00:00Z", 1)), true, "first")
    expect(app.save(snapshot: json("2026-12-27T11:00:00Z", 1)), false, "only the time changed")
    expect(app.snapshot?.generatedAt, KerbDates.instant("2026-12-27T11:00:00Z"), "but the time is kept")
    expect(app.save(snapshot: json("2026-12-27T12:00:00Z", 2)), true, "a real change")

    // The widget was signed without the group: it can only see the keychain.
    let widget = KerbShared(channels: [keychain])
    let first = KerbAction(id: "one", amount: 750, categoryPk: "3", at: at("2026-12-27 12:00"))
    let second = KerbAction(id: "two", amount: 200, categoryPk: "9", at: at("2026-12-27 12:01"))
    expect(widget.add(second), true, "added")
    expect(widget.add(first), true, "added")
    expect(widget.add(first), true, "adding twice is one purchase")
    expect(app.pending(), [first, second], "the app sees both, oldest first")
    expect(app.pending().first?.json,
           "{\"amount\":750,\"at\":\"2026-12-27T12:00:00Z\",\"categoryPk\":\"3\",\"id\":\"one\",\"type\":\"spend\"}", "as agreed")
    app.save(applePay: [KerbSpend(amount: 340, at: at("2026-12-27 09:00"), food: false)])
    expect(widget.spends(widget.snapshot).map(\.amount), [340, 750, 200], "Apple Pay taps and purchases")
    expect(widget.spends(widget.snapshot).map(\.food), [false, true, false], "food by category")
    expect(widget.spends(widget.snapshot).map(\.counted), [0, 750, 50], "cash out covers the oldest first")
    expect(app.removeAction("one"), true, "cleared")
    expect(widget.removeAction("one"), false, "too late to undo")
    expect(widget.pending(), [second], "the other is untouched")

    // The group is left over from an older install, with an older snapshot.
    let late = KerbShared(channels: [keychain])
    _ = late.save(snapshot: json("2026-12-28T10:00:00Z", 9))
    expect(app.snapshot?.days.first?.week?.spent, 9, "the newest wins")
    expect(app.add(KerbAction(id: "three", amount: 1, categoryPk: "3", at: Date())), true, "added")
    expect(keychain.keys(prefix: "action.").count, 2, "goes where the newest snapshot came from")

    // Many at once from both sides.
    DispatchQueue.concurrentPerform(iterations: 200) { i in
      let id = "n\(i)"
      _ = widget.add(KerbAction(id: id, amount: 100, categoryPk: "3", at: Date()))
      if i % 2 == 0 { app.removeAction(id) }
    }
    expect(app.pending().filter { $0.id.hasPrefix("n") }.count, 100, "none lost, none left behind")
  }

  static func profile() {
    func bytes(_ groups: String) -> Data {
      Data([0x30, 0x82, 0xff, 0x00]) + Data("""
      <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
      <key>ApplicationIdentifierPrefix</key><array><string>AAAAAAAAAA</string></array>
      <key>Entitlements</key><dict><key>com.apple.security.application-groups</key><array>\(groups)</array></dict>
      </dict></plist>
      """.utf8) + Data([0x00, 0xfe])
    }
    let renamed = KerbProfile(bytes("<string>group.zeta</string><string>group.AAAAAAAAAA.dev.omarm.kerb</string><string>group.*</string>"))
    expect(renamed.groups, ["group.AAAAAAAAAA.dev.omarm.kerb", "group.dev.omarm.kerb", "group.zeta"], "renamed group first, wildcards out")
    expect(renamed.keychainGroups, ["AAAAAAAAAA.dev.omarm.kerb.shared"], "keychain")
    expect(KerbProfile(nil).groups, ["group.dev.omarm.kerb"], "no profile")
    expect(KerbProfile(Data("<plist junk".utf8)).keychainGroups, [], "junk")
  }
}
