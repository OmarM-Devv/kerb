import AppIntents
import Foundation

/// The Control Centre button. It is in both targets because iOS runs it in the
/// app, which it opens first; the app then follows its own kerb://add link.
@available(iOS 18.0, *)
struct OpenQuickAddIntent: AppIntent {
  static var title: LocalizedStringResource = "Add a purchase"
  static var description = IntentDescription("Opens Kerb ready to add a purchase.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    if let url = URL(string: "kerb://add") { KerbOpen.follow?(url) }
    return .result()
  }
}

/// Set by the app when it starts. Nil inside the widgets.
enum KerbOpen {
  static var follow: (@MainActor (URL) -> Void)?
}
