import SwiftUI
import WidgetKit

struct FoodSwapWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: KerbKind.swap, provider: KerbProvider()) { entry in
      FoodSwapView(entry: entry)
    }
    .configurationDisplayName("What eating out could have been")
    .description("Two months of eating out, and what else the money would do.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

private struct FoodSwapView: View {
  @Environment(\.widgetFamily) private var family
  let entry: KerbEntry

  var body: some View {
    let state = SwapState(entry)
    KerbStage(link: "kerb://food") {
      if family == .systemMedium { SwapMedium(state: state) } else { SwapSmall(state: state) }
    }
  }
}

struct SwapState {
  var swap: KerbSnapshot.Swap?
  var idea: KerbSnapshot.Idea?
  var more = false
  var since: Date?
  var prompt = KerbPrompt.empty("Then see what eating out adds up to.")

  init(_ entry: KerbEntry) {
    switch entry.now {
    case .empty: break
    case .blocked: prompt = .blocked()
    case .outdated: prompt = .outdated()
    case .ready(_, let swap, let staleSince):
      self.swap = swap
      since = staleSince
      prompt = KerbPrompt(title: "No eating out", text: "Nothing in the last 2 months.", symbol: "checkmark.circle.fill")
      if let ideas = swap?.ideas, !ideas.isEmpty {
        idea = ideas[max(0, entry.idea) % ideas.count]
        more = ideas.count > 1
      }
    }
  }

  /// "You'd have kept £91 at £25 a week".
  func kept(_ swap: KerbSnapshot.Swap) -> String? {
    guard let kept = swap.couldHaveKept, kept > 0 else { return nil }
    return ["You'd have kept \(KerbMoney.tidy(kept))", swap.limitLabel].compactMap { $0 }.joined(separator: " ")
  }
}

struct SwapSmall: View {
  @Environment(\.kerb) private var kerb
  let state: SwapState

  var body: some View {
    if let swap = state.swap {
      VStack(alignment: .leading, spacing: 0) {
        KerbLine("Eating out \(swap.label)", 13, .bold)
        KerbHero(pence: swap.spent, size: 38).padding(.top, 2)
        Spacer(minLength: 4)
        if let idea = state.idea {
          KerbRuleAcross()
          IdeaButton(more: state.more) {
            HStack(alignment: .center, spacing: 8) {
              Image(systemName: idea.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(kerb.action)
                .frame(width: 20)
              VStack(alignment: .leading, spacing: 0) {
                KerbLine("Could have been", 11, color: kerb.ink2)
                KerbLine(idea.text, 13, .bold, color: kerb.actionInk, lines: 2)
              }
              Spacer(minLength: 0)
            }
            .padding(.top, 6)
          }
          .accessibilityLabel(Text(verbatim: "Could have been \(idea.text)"))
        } else if let kept = state.kept(swap) {
          KerbLine(kept, 13, .bold, color: kerb.actionInk, lines: 2).privacySensitive()
        }
        KerbAsOf(since: state.since)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    } else {
      state.prompt
    }
  }
}

struct SwapMedium: View {
  @Environment(\.kerb) private var kerb
  let state: SwapState

  var body: some View {
    if let swap = state.swap {
      HStack(spacing: 14) {
        VStack(alignment: .leading, spacing: 0) {
          KerbLine("Eating out \(swap.label)", 13, .bold)
          KerbHero(pence: swap.spent, size: 44).padding(.top, 2)
          Spacer(minLength: 4)
          if let kept = state.kept(swap) {
            KerbLine(kept, 13, color: kerb.ink2, lines: 2).privacySensitive()
          }
          KerbAsOf(since: state.since)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        if let idea = state.idea {
          IdeaButton(more: state.more) {
            VStack(alignment: .leading, spacing: 0) {
              HStack {
                KerbLine("Could have been", 12, color: kerb.actionInk)
                Spacer(minLength: 4)
                if state.more {
                  Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(kerb.actionInk)
                }
              }
              Spacer(minLength: 4)
              Image(systemName: idea.symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(kerb.action)
                .widgetAccentable()
              KerbLine(idea.text, 15, .bold, color: kerb.actionInk, lines: 2).padding(.top, 4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(kerb.actionTint))
          }
          .accessibilityLabel(Text(verbatim: "Could have been \(idea.text)"))
        }
      }
    } else {
      state.prompt
    }
  }
}

/// A button only when there is another idea to show.
private struct IdeaButton<Label: View>: View {
  let more: Bool
  @ViewBuilder let label: () -> Label

  var body: some View {
    if more {
      Button(intent: NextIdeaIntent()) { label().contentShape(Rectangle()) }
        .buttonStyle(KerbPress())
        .accessibilityHint(Text("Shows another idea"))
    } else {
      label()
    }
  }
}

private struct KerbRuleAcross: View {
  @Environment(\.kerb) private var kerb

  var body: some View {
    Rectangle().fill(kerb.line).frame(height: 1).accessibilityHidden(true)
  }
}
