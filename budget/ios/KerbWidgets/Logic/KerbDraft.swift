import Foundation

/// The purchase being tapped in on the quick add widget. [id] is chosen with
/// the first tap and becomes the purchase's own id, so saving twice (a double
/// tap, or a kill half way) can only ever make one purchase.
struct KerbDraft: Codable, Equatable {
  static let life: TimeInterval = 5 * 60
  static let most = 99_999

  var id: String
  var amount: Int
  var touched: Date

  /// The amount after one more tap. An old draft starts again from nothing.
  static func adding(_ pence: Int, to draft: KerbDraft?, now: Date) -> KerbDraft {
    guard let draft = draft?.live(now) else {
      return KerbDraft(id: UUID().uuidString, amount: min(pence, most), touched: now)
    }
    return KerbDraft(id: draft.id, amount: min(draft.amount + pence, most), touched: now)
  }

  func live(_ now: Date) -> KerbDraft? {
    // A touch in the future means the clock moved: let it go too.
    let age = now.timeIntervalSince(touched)
    return amount > 0 && age < KerbDraft.life && age > -KerbDraft.life ? self : nil
  }
}

/// The purchase just saved from the widget, shown with Undo for a while.
struct KerbAdded: Codable, Equatable {
  var id: String
  var amount: Int
  var name: String
  var at: Date

  func live(_ now: Date) -> KerbAdded? {
    let age = now.timeIntervalSince(at)
    return age < KerbDraft.life && age > -KerbDraft.life ? self : nil
  }
}

/// What the top line of the quick add widget says.
enum KerbQuick: Equatable {
  case idle
  case typing(KerbDraft)
  case added(KerbAdded, canUndo: Bool)

  static func at(_ now: Date, draft: KerbDraft?, added: KerbAdded?, pending: Set<String>) -> KerbQuick {
    if let draft = draft?.live(now) { return .typing(draft) }
    if let added = added?.live(now) { return .added(added, canUndo: pending.contains(added.id)) }
    return .idle
  }
}
