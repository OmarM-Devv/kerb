import SwiftUI
import WidgetKit

struct SafeToSpendWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: KerbKind.safe, provider: KerbProvider()) { entry in
      SafeToSpendView(entry: entry)
    }
    .configurationDisplayName("Safe to spend")
    .description("What you can spend today and still reach payday.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
  }
}

private struct SafeToSpendView: View {
  @Environment(\.widgetFamily) private var family
  let entry: KerbEntry

  var body: some View {
    let state = SafeState(entry.now)
    KerbStage(alert: state.isOver && family.isHome, link: "kerb://home") {
      switch family {
      case .systemMedium: SafeMedium(state: state)
      case .accessoryRectangular: SafeRectangle(state: state)
      case .accessoryCircular: SafeCircle(state: state)
      case .accessoryInline: SafeInline(state: state)
      default: SafeSmall(state: state)
      }
    }
  }
}

extension WidgetFamily {
  var isHome: Bool { self == .systemSmall || self == .systemMedium }
}

/// Safe to spend in words, the same in every size.
struct SafeState {
  enum Kind { case ready, empty, blocked, outdated, noPayday }

  var kind: Kind
  var safe: KerbSnapshot.Safe?
  var bill: KerbSnapshot.Bill?
  var today = ""
  var since: Date?

  init(_ now: KerbNow) {
    switch now {
    case .empty: kind = .empty
    case .blocked: kind = .blocked
    case .outdated: kind = .outdated
    case .ready(let day, _, let staleSince):
      kind = day.safe == nil ? .noPayday : .ready
      safe = day.safe
      bill = day.nextBill
      today = day.day
      since = staleSince
    }
  }

  var isOver: Bool { safe?.over ?? false }
  var hero: Int { isOver ? 0 : max(0, safe?.today ?? 0) }

  var trouble: String? {
    guard let safe, safe.over else { return nil }
    return safe.left < 0 ? "Over by \(KerbMoney.tidy(-safe.left))" : "Over budget"
  }

  var left: String { KerbMoney.tidy(max(0, safe?.left ?? 0)) }

  var payday: String {
    let days = safe?.daysToPayday ?? 1
    return days == 1 ? "Payday tomorrow" : "\(days) days to payday"
  }

  var prompt: KerbPrompt {
    switch kind {
    case .blocked: return .blocked()
    case .outdated: return .outdated()
    case .noPayday:
      return KerbPrompt(title: "Set your payday", text: "Then see what’s safe to spend each day.", symbol: "calendar")
    default: return .empty("Then see what’s safe to spend here.")
    }
  }

  /// The prompt in a few words, for the lock screen.
  var short: String { kind == .noPayday ? "Set your payday" : "Open Kerb" }
}

struct SafeSmall: View {
  @Environment(\.kerb) private var kerb
  let state: SafeState

  var body: some View {
    if state.kind == .ready {
      VStack(alignment: .leading, spacing: 0) {
        KerbLine("Safe to spend today", 13, .bold)
        KerbHero(pence: state.hero, size: 44, color: state.isOver ? kerb.alertInk : nil)
          .padding(.top, 2)
        Spacer(minLength: 4)
        Group {
          if let trouble = state.trouble {
            KerbLine(trouble, 13, .bold, color: kerb.alertInk)
          } else {
            KerbLine("\(state.left) left", 13, .bold)
          }
        }
        .privacySensitive()
        KerbLine(state.payday, 12, color: state.isOver ? kerb.ink : kerb.ink2)
        KerbAsOf(since: state.since)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
    } else {
      state.prompt
    }
  }
}

struct SafeMedium: View {
  @Environment(\.kerb) private var kerb
  let state: SafeState

  var body: some View {
    if state.kind == .ready {
      HStack(spacing: 16) {
        VStack(alignment: .leading, spacing: 0) {
          KerbLine("Safe to spend today", 13, .bold)
          KerbHero(pence: state.hero, size: 52, color: state.isOver ? kerb.alertInk : nil)
            .padding(.top, 2)
          Spacer(minLength: 4)
          if let trouble = state.trouble {
            KerbLine(trouble, 13, .bold, color: kerb.alertInk).privacySensitive()
          }
          KerbLine(state.payday, 13, color: state.isOver ? kerb.ink : kerb.ink2)
          KerbAsOf(since: state.since)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        KerbRule()
        VStack(alignment: .leading, spacing: 0) {
          fact("Left to payday", state.left)
          if let bill = state.bill {
            Spacer(minLength: 6)
            fact("Next bill, \(KerbDates.words(bill.day, from: state.today))", KerbMoney.tidy(bill.amount), bill.name)
          }
        }
        .frame(width: 128, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
      }
      .accessibilityElement(children: .combine)
    } else {
      state.prompt
    }
  }

  private func fact(_ title: String, _ amount: String, _ detail: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      KerbLine(title, 12, color: state.isOver ? kerb.ink : kerb.ink2)
      KerbLine(amount, 18, .bold).privacySensitive()
      if let detail { KerbLine(detail, 12, color: state.isOver ? kerb.ink : kerb.ink2) }
    }
  }
}

struct SafeRectangle: View {
  let state: SafeState

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Safe to spend").font(.headline).widgetAccentable()
      if state.kind == .ready {
        Text(verbatim: KerbMoney.exact(state.hero)).font(.system(.title2, design: .rounded, weight: .bold))
          .privacySensitive()
        Text(verbatim: state.trouble ?? state.payday).font(.caption).foregroundStyle(.secondary)
          .privacySensitive(state.trouble != nil)
      } else {
        Text(verbatim: state.short).foregroundStyle(.secondary)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

struct SafeCircle: View {
  let state: SafeState

  var body: some View {
    ZStack {
      AccessoryWidgetBackground()
      VStack(spacing: -1) {
        if state.kind == .ready {
          Text(verbatim: KerbMoney.tiny(state.hero))
            .font(.system(size: 20, weight: .bold, design: .rounded))
            .privacySensitive()
            .widgetAccentable()
          Text("safe").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        } else {
          Image(systemName: "sterlingsign").font(.system(size: 20, weight: .bold)).widgetAccentable()
        }
      }
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .padding(6)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: state.kind == .ready
      ? "\(KerbMoney.exact(state.hero)) safe to spend today" : "Safe to spend. \(state.short)"))
  }
}

struct SafeInline: View {
  let state: SafeState

  var body: some View {
    Text(verbatim: state.kind == .ready ? "\(KerbMoney.exact(state.hero)) safe today" : state.short)
      .privacySensitive(state.kind == .ready)
  }
}
