import SwiftUI
import UIKit
import WidgetKit

// Draws every widget in every state to PNG, for looking at without a phone.
// Run by render.sh in a simulator. All figures are invented.

@main
struct RenderApp: App {
  var body: some Scene {
    WindowGroup {
      Text(verbatim: "Drawing").task {
        do {
          try Gallery().draw()
          print("DREW ALL")
          exit(0)
        } catch {
          print("FAILED \(error)")
          exit(1)
        }
      }
    }
  }
}

enum Frame {
  case home(CGSize), lock(CGSize)

  static let small = Frame.home(CGSize(width: 170, height: 170))
  static let medium = Frame.home(CGSize(width: 364, height: 170))
  /// The smaller of today's phones.
  static let smallest = Frame.home(CGSize(width: 158, height: 158))
  static let narrow = Frame.home(CGSize(width: 338, height: 158))
  static let rectangle = Frame.lock(CGSize(width: 172, height: 76))
  static let circle = Frame.lock(CGSize(width: 76, height: 76))
  static let inline = Frame.lock(CGSize(width: 257, height: 26))

  var size: CGSize {
    switch self {
    case .home(let size), .lock(let size): return size
    }
  }
}

struct Shot: Identifiable {
  let id: String
  let frame: Frame
  var margin: CGFloat = 16
  var alert = false
  let view: AnyView

  init<V: View>(_ id: String, _ frame: Frame, margin: CGFloat = 16, alert: Bool = false, @ViewBuilder view: () -> V) {
    self.id = id
    self.frame = frame
    self.margin = margin
    self.alert = alert
    self.view = AnyView(view())
  }
}

enum Style: String, CaseIterable {
  case light, dark, tinted
}

/// One widget as the phone would draw it.
struct Tile: View {
  let shot: Shot
  let style: Style

  var body: some View {
    let palette: KerbPalette = style == .tinted || !home ? .system : style == .dark ? .dark : .light
    shot.view
      .padding(home ? shot.margin : 0)
      .frame(width: shot.frame.size.width, height: shot.frame.size.height)
      .environment(\.kerb, palette)
      .background(back(palette))
      .clipShape(RoundedRectangle(cornerRadius: home ? 27 : 0, style: .continuous))
      .environment(\.colorScheme, style == .light && home ? .light : .dark)
  }

  private var home: Bool {
    if case .home = shot.frame { return true }
    return false
  }

  @ViewBuilder private func back(_ palette: KerbPalette) -> some View {
    if home { style == .tinted ? Color.white.opacity(0.16) : shot.alert ? palette.alertTint : palette.card }
  }
}

struct Sheet: View {
  let shots: [Shot]

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      ForEach(shots) { shot in
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: shot.id).font(.system(size: 12)).foregroundStyle(Color.white)
          HStack(spacing: 14) {
            ForEach(Style.allCases, id: \.self) { style in Tile(shot: shot, style: style) }
          }
        }
      }
    }
    .padding(20)
    .background(LinearGradient(colors: [KerbPalette.hex(0x3D5A80), KerbPalette.hex(0x6B4E71)],
                               startPoint: .topLeading, endPoint: .bottomTrailing))
  }
}

@MainActor
struct Gallery {
  func draw() throws {
    let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    for (name, shots) in [("safe", safe()), ("quick", quick()), ("food", food()), ("swap", swap()), ("lock", lock())] {
      // Tall sheets are split: one image has a largest size.
      for start in stride(from: 0, to: shots.count, by: 5) {
        try save(Sheet(shots: Array(shots[start..<min(start + 5, shots.count)])),
                 to: folder.appendingPathComponent("\(name)-\(start / 5 + 1).png"))
      }
    }
  }

  private func save<V: View>(_ view: V, to file: URL) throws {
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: file)
    print("drew \(file.lastPathComponent)")
  }

  // MARK: Figures

  private func day(_ change: (inout KerbSnapshot.Day) -> Void = { _ in }) -> KerbSnapshot.Day {
    var day = KerbSample.day
    day.day = "2026-12-27"
    day.nextBill = KerbSnapshot.Bill(name: "Rent", amount: 65000, day: "2027-01-01")
    change(&day)
    return day
  }

  private func now(_ day: KerbSnapshot.Day, swap: KerbSnapshot.Swap? = KerbSample.swap, stale: Bool = false) -> KerbNow {
    .ready(day, swap: swap, staleSince: stale ? KerbDates.noon("2026-12-25") : nil)
  }

  private var over: KerbSnapshot.Day {
    day { $0.safe = KerbSnapshot.Safe(today: 0, left: -8420, daysToPayday: 4, over: true) }
  }

  private var big: KerbSnapshot.Day {
    day {
      $0.safe = KerbSnapshot.Safe(today: 1234567, left: 98765432, daysToPayday: 31, over: false)
      $0.nextBill = KerbSnapshot.Bill(name: "Council tax and water rates, shared house", amount: 1234567, day: "2026-12-28")
      $0.week = KerbSnapshot.Week(spent: 123456, cap: 1000000, streak: 24, start: nil)
      $0.month = KerbSnapshot.Month(spent: 1234567, label: "Dec", soFarLastMonth: 98765, average: 90000)
      $0.months = zip(["Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], [99000, 76000, 0, 88000, 940000, 1234567])
        .map { KerbSnapshot.Bar(label: $0, total: $1) }
    }
  }

  private func safe() -> [Shot] {
    let states: [(String, KerbNow)] = [
      ("normal", now(day())), ("over", now(over)), ("big", now(big)),
      ("stale, payday tomorrow, no bill", now(day { $0.nextBill = nil; $0.safe?.daysToPayday = 1 }, stale: true)),
      ("no payday set", now(day { $0.safe = nil })), ("empty", .empty), ("blocked", .blocked), ("outdated", .outdated),
    ]
    return states.map { name, now in
      let state = SafeState(now)
      return Shot("Safe small, \(name)", .small, alert: state.isOver) { SafeSmall(state: state) }
    } + [Shot("Safe small, stale, small phone", .smallest) { SafeSmall(state: SafeState(now(day(), stale: true))) }]
      + states.prefix(5).map { name, now in
        let state = SafeState(now)
        return Shot("Safe medium, \(name)", .medium, alert: state.isOver) { SafeMedium(state: state) }
      } + [Shot("Safe medium, small phone", .narrow) { SafeMedium(state: SafeState(now(day()))) }]
  }

  private func quick() -> [Shot] {
    let at = Date()
    let long = [
      KerbSnapshot.Category(pk: "1", name: "Entertainment", symbol: "popcorn.fill", colour: "8A5A9E", food: false),
      KerbSnapshot.Category(pk: "2", name: "Health and fitness", symbol: "dumbbell.fill", colour: "2E8A74", food: false),
      KerbSnapshot.Category(pk: "3", name: "Bills", symbol: "bolt.fill", colour: "F2C94C", food: false),
    ]
    func state(_ quick: KerbQuick, _ categories: [KerbSnapshot.Category] = KerbSample.categories) -> QuickState {
      QuickState(KerbEntry(date: at, now: now(day()), categories: categories, quick: quick))
    }
    let added = KerbAdded(id: "a", amount: 750, name: "Eating out", at: at)
    let states: [(String, QuickState)] = [
      ("ready", state(.idle)),
      ("typing", state(.typing(KerbDraft(id: "a", amount: 750, touched: at)))),
      ("just added", state(.added(added, canUndo: true))),
      ("already in Kerb", state(.added(added, canUndo: false))),
      ("typing a lot, long names", state(.typing(KerbDraft(id: "a", amount: 99_950, touched: at)), long)),
      ("nothing shared", state(.idle, [])),
    ]
    return states.map { name, s in Shot("Quick medium, \(name)", .medium, margin: 0) { QuickMedium(state: s) } }
      + [Shot("Quick medium, small phone", .narrow, margin: 0) { QuickMedium(state: states[1].1) }]
      + states.map { name, s in Shot("Quick small, \(name)", .small, margin: 0) { QuickSmall(state: s) } }
      + [Shot("Quick small, small phone", .smallest, margin: 0) { QuickSmall(state: states[1].1) }]
  }

  private func food() -> [Shot] {
    let over = day { $0.week = KerbSnapshot.Week(spent: 3110, cap: 2500, streak: 0, start: nil) }
    let states: [(String, KerbNow)] = [
      ("normal", now(day())), ("over", now(over)), ("big", now(big)),
      ("nothing spent", now(day {
        $0.week?.spent = 0
        $0.month = KerbSnapshot.Month(spent: 0, label: "Dec", soFarLastMonth: nil, average: nil)
        $0.months = [KerbSnapshot.Bar(label: "Dec", total: 0)]
      })),
      ("empty", .empty),
    ]
    return states.map { name, now in Shot("Eating out small, \(name)", .small) { FoodSmall(state: FoodState(now)) } }
      + states.map { name, now in
        Shot("Eating out medium, month, \(name)", .medium) { FoodMedium(state: FoodState(now), byMonth: true) }
      }
      + states.prefix(3).map { name, now in
        Shot("Eating out medium, week, \(name)", .medium) { FoodMedium(state: FoodState(now), byMonth: false) }
      }
      + [Shot("Eating out medium, small phone", .narrow) { FoodMedium(state: FoodState(now(day(), stale: true)), byMonth: true) }]
  }

  private func swap() -> [Shot] {
    func state(_ swap: KerbSnapshot.Swap?, _ idea: Int = 0) -> SwapState {
      SwapState(KerbEntry(date: Date(), now: now(day(), swap: swap), idea: idea))
    }
    let big = KerbSnapshot.Swap(
      spent: 1234567, label: "since 27 Oct", couldHaveKept: 987654, limitLabel: "at £25 a week",
      ideas: [KerbSnapshot.Idea(text: "The rest of your £12,500 house deposit goal", symbol: "house.fill")])
    let bare = KerbSnapshot.Swap(spent: 420, label: "since 20 Dec", couldHaveKept: nil, limitLabel: nil, ideas: [])
    let states: [(String, SwapState)] = [
      ("normal", state(KerbSample.swap)), ("another idea", state(KerbSample.swap, 1)), ("big, long", state(big)),
      ("little to say", state(bare)), ("none", state(nil)),
    ]
    return states.map { name, s in Shot("Swap small, \(name)", .small) { SwapSmall(state: s) } }
      + states.map { name, s in Shot("Swap medium, \(name)", .medium) { SwapMedium(state: s) } }
  }

  private func lock() -> [Shot] {
    let states: [(String, KerbNow)] = [("normal", now(day())), ("over", now(over)), ("big", now(big)), ("empty", .empty)]
    return states.flatMap { name, now -> [Shot] in
      let safe = SafeState(now), food = FoodState(now)
      return [
        Shot("Lock safe, \(name)", .rectangle) { SafeRectangle(state: safe) },
        Shot("Lock safe round, \(name)", .circle) { SafeCircle(state: safe) },
        Shot("Lock inline, \(name)", .inline) { SafeInline(state: safe) },
        Shot("Lock eating out, \(name)", .rectangle) { FoodRectangle(state: food) },
        Shot("Lock eating out round, \(name)", .circle) { FoodCircle(state: food) },
      ]
    }
  }
}
