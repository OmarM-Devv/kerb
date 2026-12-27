import SwiftUI
import WidgetKit

/// Kerb's colours, from lib/kerb/theme/kerb_colors.dart. Teal is anything to
/// press, amber is food out, rose is over the limit.
struct KerbPalette {
  let card, ink, ink2, line: Color
  let want, wantTint, wantInk: Color
  let alert, alertTint, alertInk: Color
  let action, onAction, actionTint, actionInk: Color
  /// False when iOS draws the widget in its own colours (tinted, clear and
  /// lock screen). It keeps only how solid each part is, so tints have to be
  /// faint rather than pale.
  let full: Bool

  static let light = KerbPalette(
    card: hex(0xFFFFFF), ink: hex(0x0F2B28), ink2: hex(0x4F6562), line: hex(0xDDE6E3),
    want: hex(0xB98040), wantTint: hex(0xF8EBDA), wantInk: hex(0x7E5218),
    alert: hex(0xB5495F), alertTint: hex(0xF8E4E8), alertInk: hex(0x98364B),
    action: hex(0x1F6F5E), onAction: hex(0xFFFFFF), actionTint: hex(0xDDF0E9), actionInk: hex(0x1C5F50), full: true)

  static let dark = KerbPalette(
    card: hex(0x0D2B29), ink: hex(0xEAF4F1), ink2: hex(0x9DB5B0), line: hex(0x1E403D),
    want: hex(0xD0A068), wantTint: hex(0x3A3020), wantInk: hex(0xEBC592),
    alert: hex(0xD98394), alertTint: hex(0x44292F), alertInk: hex(0xF0B3BF),
    action: hex(0x78CDB0), onAction: hex(0x06231F), actionTint: hex(0x15433C), actionInk: hex(0x9ADCC6), full: true)

  static let system = KerbPalette(
    card: .clear, ink: .primary, ink2: .primary.opacity(0.7), line: .primary.opacity(0.2),
    want: .primary, wantTint: .primary.opacity(0.18), wantInk: .primary,
    alert: .primary, alertTint: .clear, alertInk: .primary,
    action: .primary, onAction: .primary, actionTint: .primary.opacity(0.18), actionInk: .primary, full: false)

  static func hex(_ value: UInt32) -> Color {
    Color(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
          blue: Double(value & 0xFF) / 255, opacity: 1)
  }

  /// A category's own colour, "B98040".
  func category(_ text: String?) -> Color {
    guard full, let text, text.count == 6, let value = UInt32(text, radix: 16) else { return action }
    return KerbPalette.hex(value)
  }
}

private struct KerbPaletteKey: EnvironmentKey {
  static let defaultValue = KerbPalette.light
}

extension EnvironmentValues {
  var kerb: KerbPalette {
    get { self[KerbPaletteKey.self] }
    set { self[KerbPaletteKey.self] = newValue }
  }
}

/// Avenir, as in the app: iOS has it built in.
extension Font {
  static func kerb(_ size: CGFloat, _ weight: KerbWeight = .regular) -> Font {
    .custom(weight.rawValue, size: size, relativeTo: .body)
  }
}

enum KerbWeight: String {
  case regular = "Avenir-Medium"
  case bold = "Avenir-Heavy"
  case hero = "Avenir-Black"
}

/// A line of text that shrinks a little before it is cut short.
struct KerbLine: View {
  @Environment(\.kerb) private var kerb
  let text: String
  var size: CGFloat = 13
  var weight: KerbWeight = .regular
  var color: Color?
  var lines = 1

  init(_ text: String, _ size: CGFloat = 13, _ weight: KerbWeight = .regular, color: Color? = nil, lines: Int = 1) {
    self.text = text
    self.size = size
    self.weight = weight
    self.color = color
    self.lines = lines
  }

  var body: some View {
    Text(verbatim: text)
      .font(.kerb(size, weight))
      .foregroundStyle(color ?? kerb.ink)
      .lineLimit(lines)
      .minimumScaleFactor(0.75)
      .fixedSize(horizontal: false, vertical: lines > 1)
  }
}

/// The one big number: "£18.40" with the £ and pence smaller, as in the app.
struct KerbHero: View {
  @Environment(\.kerb) private var kerb
  let pence: Int
  let size: CGFloat
  var color: Color?

  var body: some View {
    let parts = KerbMoney.parts(pence)
    // Past a thousand the pence only make the pounds harder to read.
    let tail = abs(pence) >= 100_000 ? "" : parts.pence
    let small = Font.kerb(size * 0.6, .hero)
    Text("\(Text(verbatim: "£").font(small))\(Text(verbatim: parts.pounds))\(Text(verbatim: tail).font(small))")
      .font(.kerb(size, .hero))
      .foregroundStyle(color ?? kerb.ink)
      .lineLimit(1)
      .minimumScaleFactor(0.4)
      .contentTransition(.numericText(value: Double(pence)))
      .widgetAccentable()
      .privacySensitive()
      .accessibilityLabel(Text(verbatim: KerbMoney.exact(pence)))
  }
}

/// How much of a limit is used. Full and rose once it's over.
struct KerbMeter: View {
  @Environment(\.kerb) private var kerb
  let spent: Int
  let cap: Int
  var height: CGFloat = 8

  var body: some View {
    let over = spent > cap
    let share = cap > 0 ? min(1, max(0, Double(spent) / Double(cap))) : 1
    GeometryReader { space in
      ZStack(alignment: .leading) {
        Capsule().fill(over ? kerb.alertTint : kerb.wantTint)
        if spent > 0 {
          Capsule().fill(over ? kerb.alert : kerb.want)
            .frame(width: max(height, space.size.width * share))
            .widgetAccentable()
        }
      }
    }
    .frame(height: height)
    .privacySensitive()
    .accessibilityHidden(true)
  }
}

/// What to do when there is nothing to show, in one sentence.
struct KerbPrompt: View {
  @Environment(\.kerb) private var kerb
  let title: String
  let text: String
  var symbol = "arrow.up.forward.app"

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Image(systemName: symbol)
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(kerb.action)
        .widgetAccentable()
      Spacer(minLength: 0)
      KerbLine(title, 15, .bold, lines: 3)
      KerbLine(text, 12, color: kerb.ink2, lines: 3)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  static func outdated() -> KerbPrompt {
    KerbPrompt(title: "Open Kerb to update", text: "It’s been a while since it was last open.")
  }

  static func blocked() -> KerbPrompt {
    KerbPrompt(title: "Tap to open Kerb", text: "The way Kerb was installed stops widgets seeing your figures.")
  }

  static func empty(_ text: String) -> KerbPrompt {
    KerbPrompt(title: "Open Kerb once", text: text)
  }
}

/// "As of Sat 26 Dec", only when the figures are over a day old.
struct KerbAsOf: View {
  @Environment(\.kerb) private var kerb
  let since: Date?

  var body: some View {
    if let since { KerbLine("As of \(KerbDates.short(since))", 10, color: kerb.ink2) }
  }
}

/// A hairline between two parts of a widget.
struct KerbRule: View {
  @Environment(\.kerb) private var kerb

  var body: some View {
    Rectangle().fill(kerb.line).frame(width: 1).accessibilityHidden(true)
  }
}

/// A press that shows. Widgets draw their own buttons.
struct KerbPress: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(configuration.isPressed ? 0.5 : 1)
  }
}
