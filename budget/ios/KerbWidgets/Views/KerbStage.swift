import SwiftUI
import WidgetKit

/// The background and colours around a widget's own view: Kerb's in light and
/// dark, and nothing at all where iOS draws widgets in its own.
struct KerbStage<Content: View>: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.widgetRenderingMode) private var mode
  var alert = false
  let link: String
  @ViewBuilder let content: () -> Content

  var body: some View {
    let palette = KerbStage.palette(scheme, mode)
    content()
      .environment(\.kerb, palette)
      .dynamicTypeSize(...DynamicTypeSize.xLarge)
      .widgetURL(URL(string: link))
      .containerBackground(for: .widget) { alert ? palette.alertTint : palette.card }
  }

  static func palette(_ scheme: ColorScheme, _ mode: WidgetRenderingMode) -> KerbPalette {
    guard mode == .fullColor else { return .system }
    return scheme == .dark ? .dark : .light
  }
}
