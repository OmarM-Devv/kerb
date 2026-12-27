import SwiftUI
import WidgetKit

struct QuickAddWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: KerbKind.quick, provider: KerbProvider()) { entry in
      QuickAddView(entry: entry)
    }
    .configurationDisplayName("Quick add")
    .description("Log cash in two taps, without opening Kerb.")
    .supportedFamilies([.systemMedium, .systemSmall])
    // Its own margins, so every button can be big enough for a thumb.
    .contentMarginsDisabled()
  }
}

private struct QuickAddView: View {
  @Environment(\.widgetFamily) private var family
  let entry: KerbEntry

  var body: some View {
    KerbStage(link: "kerb://add") {
      let state = QuickState(entry)
      if family == .systemMedium { QuickMedium(state: state) } else { QuickSmall(state: state) }
    }
  }
}

struct QuickState {
  var quick: KerbQuick
  var categories: [KerbSnapshot.Category]
  /// False until there are categories to save to: the buttons then open Kerb.
  var saves: Bool
  var safeToday: Int?

  init(_ entry: KerbEntry) {
    quick = entry.quick
    categories = entry.categories
    saves = !entry.categories.isEmpty
    if case .ready(let day, _, _) = entry.now, let safe = day.safe {
      safeToday = safe.over ? 0 : max(0, safe.today)
    }
  }

  var typed: Int? {
    if case .typing(let draft) = quick { return draft.amount }
    return nil
  }
}

struct QuickMedium: View {
  let state: QuickState

  var body: some View {
    VStack(spacing: 6) {
      QuickTop(state: state, size: 30)
      HStack(spacing: 6) {
        ForEach([50, 100, 200, 500, 1000], id: \.self) { AmountChip(pence: $0, works: state.saves) }
      }
      if state.saves {
        HStack(spacing: 6) {
          ForEach(state.categories.prefix(4), id: \.pk) { CategoryChip(category: $0, ready: state.typed != nil, links: true) }
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct QuickSmall: View {
  let state: QuickState

  var body: some View {
    VStack(spacing: 6) {
      QuickTop(state: state, size: 26, small: true)
      if state.saves {
        HStack(spacing: 6) {
          ForEach([100, 200, 500], id: \.self) { AmountChip(pence: $0, works: true) }
        }
        HStack(spacing: 6) {
          ForEach(state.categories.prefix(2), id: \.pk) { CategoryChip(category: $0, ready: state.typed != nil, links: false) }
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// What has been tapped so far, or what was just saved.
private struct QuickTop: View {
  @Environment(\.kerb) private var kerb
  let state: QuickState
  let size: CGFloat
  var small = false

  var body: some View {
    HStack(spacing: 8) {
      switch state.quick {
      case .idle:
        VStack(alignment: .leading, spacing: 0) {
          KerbLine("Quick add", 15, .bold)
          KerbLine(hint, 12, color: kerb.ink2, lines: state.saves ? 1 : 3)
        }
        Spacer(minLength: 0)
      case .typing(let draft):
        KerbHero(pence: draft.amount, size: size)
        Spacer(minLength: 0)
        Button(intent: ClearAmountIntent()) {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 22))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(kerb.ink2)
            .frame(width: 44, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(KerbPress())
        .padding(.trailing, -8)
        .accessibilityLabel(Text("Clear the amount"))
      case .added(let added, let canUndo):
        VStack(alignment: .leading, spacing: 0) {
          KerbLine(small ? "Added \(KerbMoney.tidy(added.amount))" : "Added \(KerbMoney.tidy(added.amount)) to \(added.name)",
                   15, .bold)
          KerbLine(after(added, canUndo), 12, color: kerb.ink2)
        }
        .privacySensitive()
        Spacer(minLength: 0)
        if canUndo {
          Button(intent: UndoSpendIntent()) {
            KerbLine("Undo", 13, .bold, color: kerb.actionInk)
              .padding(.horizontal, small ? 8 : 14)
              .frame(height: 32)
              .background(Capsule().fill(kerb.actionTint))
              .frame(minWidth: 44, minHeight: 40)
              .contentShape(Rectangle())
          }
          .buttonStyle(KerbPress())
          .accessibilityLabel(Text(verbatim: "Undo \(KerbMoney.exact(added.amount)) in \(added.name)"))
        }
      }
    }
    .padding(.leading, 4)
    .frame(height: state.saves ? 40 : nil)
  }

  private var hint: String {
    if !state.saves { return small ? "Tap to add a purchase in Kerb" : "Pick an amount to add it in Kerb" }
    return small ? "Amount, then what" : "Tap an amount, then what it was"
  }

  private func after(_ added: KerbAdded, _ canUndo: Bool) -> String {
    if !canUndo { return "Saved in Kerb" }
    if small { return added.name }
    return state.safeToday.map { "\(KerbMoney.exact($0)) safe to spend today" } ?? "Kerb will pick it up"
  }
}

/// Adds to the amount, or opens Kerb with it when nothing can be shared.
private struct AmountChip: View {
  @Environment(\.kerb) private var kerb
  let pence: Int
  let works: Bool

  var body: some View {
    Group {
      if works {
        Button(intent: AddPoundsIntent(pence)) { face }.buttonStyle(KerbPress())
      } else if let url = URL(string: "kerb://add?amount=\(pence)") {
        Link(destination: url) { face }
      }
    }
    .accessibilityLabel(Text(verbatim: "Add \(KerbMoney.tidy(pence))"))
  }

  private var face: some View {
    KerbLine(pence < 100 ? "\(pence)p" : KerbMoney.tidy(pence), 17, .bold, color: kerb.actionInk)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(kerb.actionTint))
      .contentShape(Rectangle())
  }
}

/// Saves the amount under this category. Faint until there is an amount.
private struct CategoryChip: View {
  @Environment(\.kerb) private var kerb
  let category: KerbSnapshot.Category
  let ready: Bool
  let links: Bool

  var body: some View {
    if ready {
      Button(intent: SaveSpendIntent(category)) { face }
        .buttonStyle(KerbPress())
        .accessibilityLabel(Text(verbatim: "Save as \(category.name)"))
    } else if links, let url = URL(string: "kerb://add?category=\(category.pk)") {
      Link(destination: url) { face }
        .accessibilityLabel(Text(verbatim: "Add \(category.name) in Kerb"))
    } else {
      face.accessibilityHidden(true)
    }
  }

  private var face: some View {
    let colour = kerb.category(category.colour)
    return VStack(spacing: 1) {
      Image(systemName: category.symbol)
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(ready ? colour : kerb.ink2)
        .frame(height: 19)
      KerbLine(category.name, 11, ready ? .bold : .regular, color: ready ? kerb.ink : kerb.ink2)
    }
    .padding(.horizontal, 4)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
      .fill(ready ? (kerb.full ? colour.opacity(0.18) : kerb.actionTint) : .clear))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
      .strokeBorder(ready ? .clear : kerb.line, lineWidth: 1))
    .contentShape(Rectangle())
  }
}
