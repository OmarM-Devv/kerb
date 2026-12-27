import SwiftUI
import WidgetKit

struct FoodOutWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: KerbKind.food, provider: KerbProvider()) { entry in
      FoodOutView(entry: entry)
    }
    .configurationDisplayName("Eating out")
    .description("This week against your limit, and this month against the ones before.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
  }
}

private struct FoodOutView: View {
  @Environment(\.widgetFamily) private var family
  let entry: KerbEntry

  var body: some View {
    let state = FoodState(entry.now)
    KerbStage(link: "kerb://food") {
      switch family {
      case .systemMedium: FoodMedium(state: state, byMonth: entry.foodByMonth)
      case .accessoryRectangular: FoodRectangle(state: state)
      case .accessoryCircular: FoodCircle(state: state)
      default: FoodSmall(state: state)
      }
    }
  }
}

struct FoodState {
  var day: KerbSnapshot.Day?
  var since: Date?
  var prompt = KerbPrompt.empty("Then see what goes on eating out here.")

  init(_ now: KerbNow) {
    switch now {
    case .empty: break
    case .blocked: prompt = .blocked()
    case .outdated: prompt = .outdated()
    case .ready(let d, _, let staleSince):
      day = d.week == nil && d.month == nil ? nil : d
      since = staleSince
    }
  }

  var week: KerbSnapshot.Week? { day?.week }
  var month: KerbSnapshot.Month? { day?.month }

  /// "£12.50 left of £25", or how far over.
  func limit(_ week: KerbSnapshot.Week) -> String? {
    guard let cap = week.cap else { return nil }
    if week.spent > cap { return "\(KerbMoney.tidy(week.spent - cap)) over your \(KerbMoney.tidy(cap))" }
    return "\(KerbMoney.tidy(cap - week.spent)) left of \(KerbMoney.tidy(cap))"
  }

  func isOver(_ week: KerbSnapshot.Week) -> Bool { week.cap.map { week.spent > $0 } ?? false }

  func title(_ month: KerbSnapshot.Month) -> String {
    month.label.isEmpty ? "this month" : "in \(month.label)"
  }
}

struct FoodSmall: View {
  @Environment(\.kerb) private var kerb
  let state: FoodState

  var body: some View {
    if let week = state.week {
      VStack(alignment: .leading, spacing: 0) {
        KerbLine("Eating out this week", 13, .bold)
        KerbHero(pence: week.spent, size: 44, color: state.isOver(week) ? kerb.alertInk : nil)
          .padding(.top, 2)
        Spacer(minLength: 4)
        if let cap = week.cap, let limit = state.limit(week) {
          KerbMeter(spent: week.spent, cap: cap)
          KerbLine(limit, 13, .bold, color: state.isOver(week) ? kerb.alertInk : nil)
            .privacySensitive()
            .padding(.top, 6)
        } else if let month = state.month {
          KerbLine("\(KerbMoney.tidy(month.spent)) \(state.title(month))", 13, color: kerb.ink2).privacySensitive()
        }
        KerbAsOf(since: state.since)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
    } else if let month = state.month {
      VStack(alignment: .leading, spacing: 0) {
        KerbLine("Eating out \(state.title(month))", 13, .bold)
        KerbHero(pence: month.spent, size: 44).padding(.top, 2)
        Spacer(minLength: 4)
        if let words = KerbCompare.month(month) {
          KerbLine(words, 12, color: kerb.ink2, lines: 2).privacySensitive()
        }
        KerbAsOf(since: state.since)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
    } else {
      state.prompt
    }
  }
}

struct FoodMedium: View {
  @Environment(\.kerb) private var kerb
  let state: FoodState
  let byMonth: Bool

  var body: some View {
    if state.day == nil {
      state.prompt
    } else {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .center) {
          KerbLine("Eating out", 15, .bold)
          Spacer()
          if state.week != nil && state.month != nil {
            FoodSwitch(byMonth: byMonth)
          }
        }
        .frame(height: 28)
        if let month = state.month, byMonth || state.week == nil {
          monthView(month)
        } else if let week = state.week {
          weekView(week)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  private func monthView(_ month: KerbSnapshot.Month) -> some View {
    HStack(alignment: .bottom, spacing: 16) {
      VStack(alignment: .leading, spacing: 0) {
        KerbHero(pence: month.spent, size: 36)
        if let words = KerbCompare.month(month) {
          KerbLine(words, 12, color: kerb.ink2, lines: 2).privacySensitive()
        }
        Spacer(minLength: 4)
        if let week = state.week {
          KerbLine(weekLine(week), 12, .bold, color: state.isOver(week) ? kerb.alertInk : nil).privacySensitive()
        }
        KerbAsOf(since: state.since)
      }
      .frame(width: 138, alignment: .leading)
      .accessibilityElement(children: .combine)
      if let day = state.day, !day.months.isEmpty { FoodBars(bars: day.months) }
    }
    .padding(.top, 6)
  }

  private func weekLine(_ week: KerbSnapshot.Week) -> String {
    let spent = KerbMoney.tidy(week.spent)
    return week.cap.map { "\(spent) of \(KerbMoney.tidy($0)) this week" } ?? "\(spent) this week"
  }

  private func weekView(_ week: KerbSnapshot.Week) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        KerbHero(pence: week.spent, size: 44, color: state.isOver(week) ? kerb.alertInk : nil)
        KerbLine("this week", 13, color: kerb.ink2)
      }
      Spacer(minLength: 4)
      if let cap = week.cap, let limit = state.limit(week) {
        KerbMeter(spent: week.spent, cap: cap, height: 12)
        HStack(alignment: .firstTextBaseline) {
          KerbLine(limit, 13, .bold, color: state.isOver(week) ? kerb.alertInk : nil).privacySensitive()
          Spacer()
          if let streak = KerbCompare.streak(week.streak) { KerbLine(streak, 12, color: kerb.ink2) }
        }
        .padding(.top, 6)
      }
      KerbAsOf(since: state.since)
    }
    .accessibilityElement(children: .combine)
  }
}

/// Week or month. Each half is its own button, and says which one is on.
private struct FoodSwitch: View {
  @Environment(\.kerb) private var kerb
  let byMonth: Bool

  var body: some View {
    HStack(spacing: 0) {
      half("Week", on: !byMonth, month: false)
      half("Month", on: byMonth, month: true)
    }
    .background(Capsule().fill(kerb.actionTint).frame(height: 28))
  }

  private func half(_ title: String, on: Bool, month: Bool) -> some View {
    Button(intent: ShowFoodIntent(month: month)) {
      KerbLine(title, 12, .bold, color: on ? (kerb.full ? kerb.onAction : kerb.ink) : kerb.actionInk)
        .frame(width: 60, height: 28)
        .background(Capsule().fill(on ? (kerb.full ? kerb.action : kerb.ink.opacity(0.3)) : .clear))
        // Reaches past what is drawn, for a thumb.
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
    .buttonStyle(KerbPress())
    .padding(.vertical, -8)
    .accessibilityLabel(Text(verbatim: "Eating out by \(title.lowercased())"))
    .accessibilityAddTraits(on ? [.isSelected] : [])
  }
}

/// One bar a month, this month solid and the ones before it faint.
struct FoodBars: View {
  @Environment(\.kerb) private var kerb
  let bars: [KerbSnapshot.Bar]

  var body: some View {
    let most = max(1, bars.map(\.total).max() ?? 1)
    HStack(alignment: .bottom, spacing: 6) {
      ForEach(Array(bars.enumerated()), id: \.offset) { i, bar in
        let now = i == bars.count - 1
        VStack(spacing: 2) {
          GeometryReader { space in
            VStack(spacing: 2) {
              Spacer(minLength: 0)
              KerbLine(KerbMoney.whole(bar.total), 10, now ? .bold : .regular, color: now ? kerb.wantInk : kerb.ink2)
                .frame(height: 13)
                .privacySensitive()
              RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(now ? kerb.want : kerb.want.opacity(0.35))
                .frame(height: max(3, (space.size.height - 15) * CGFloat(bar.total) / CGFloat(most)))
                .widgetAccentable(now)
            }
            .frame(width: space.size.width)
          }
          KerbLine(bar.label, 10, now ? .bold : .regular, color: now ? kerb.wantInk : kerb.ink2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(bar.label) \(KerbMoney.whole(bar.total))"))
      }
    }
  }
}

struct FoodRectangle: View {
  let state: FoodState

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text("Eating out").font(.headline).widgetAccentable()
      if let week = state.week {
        Text(verbatim: state.limit(week) ?? "\(KerbMoney.tidy(week.spent)) this week").privacySensitive()
        if let cap = week.cap {
          KerbMeter(spent: week.spent, cap: cap, height: 6)
        } else if let month = state.month {
          Text(verbatim: "\(KerbMoney.tidy(month.spent)) \(state.title(month))").foregroundStyle(.secondary).privacySensitive()
        }
      } else if let month = state.month {
        Text(verbatim: "\(KerbMoney.tidy(month.spent)) \(state.title(month))").privacySensitive()
      } else {
        Text("Open Kerb").foregroundStyle(.secondary)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

struct FoodCircle: View {
  let state: FoodState

  var body: some View {
    let week = state.week
    let spent = week?.spent ?? state.month?.spent
    let cap = week?.cap ?? 0
    Gauge(value: cap > 0 ? min(1, Double(spent ?? 0) / Double(cap)) : 0) {
      Image(systemName: "fork.knife")
    } currentValueLabel: {
      if let spent {
        Text(verbatim: KerbMoney.tiny(spent)).privacySensitive()
      } else {
        Image(systemName: "fork.knife")
      }
    }
    .gaugeStyle(.accessoryCircularCapacity)
    .widgetAccentable()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: week.map { "Eating out this week. \(state.limit($0) ?? KerbMoney.exact($0.spent))" }
      ?? "Eating out. Open Kerb"))
  }
}
