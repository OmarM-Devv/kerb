import AppIntents
import SwiftUI
import WidgetKit

@main
struct KerbWidgetsBundle: WidgetBundle {
  var body: some Widget {
    SafeToSpendWidget()
    QuickAddWidget()
    FoodOutWidget()
    FoodSwapWidget()
    if #available(iOS 18.0, *) {
      AddControl()
    }
  }
}

/// Control Centre, the lock screen buttons and the Action button.
@available(iOS 18.0, *)
struct AddControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "KerbAdd") {
      ControlWidgetButton(action: OpenQuickAddIntent()) {
        Label("Add a purchase", systemImage: "plus.circle.fill")
      }
    }
    .displayName("Add a purchase")
    .description("Opens Kerb ready to add one.")
  }
}
