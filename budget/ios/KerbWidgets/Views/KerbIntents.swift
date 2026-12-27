import AppIntents
import WidgetKit

// The widgets' buttons. They run inside the extension: Kerb isn't opened.

enum KerbKind {
  static let safe = "KerbSafeToSpend"
  static let quick = "KerbQuickAdd"
  static let food = "KerbFoodOut"
  static let swap = "KerbFoodSwap"
}

/// One tap on £2 adds £2 to the amount.
struct AddPoundsIntent: AppIntent {
  static var title: LocalizedStringResource = "Add to the amount"
  static var isDiscoverable: Bool = false

  @Parameter(title: "Pence")
  var pence: Int

  init() {}
  init(_ pence: Int) { self.pence = pence }

  func perform() async throws -> some IntentResult {
    KerbMemory.change {
      KerbMemory.added = nil
      KerbMemory.draft = KerbDraft.adding(pence, to: KerbMemory.draft, now: Date())
    }
    WidgetCenter.shared.reloadTimelines(ofKind: KerbKind.quick)
    return .result()
  }
}

struct ClearAmountIntent: AppIntent {
  static var title: LocalizedStringResource = "Clear the amount"
  static var isDiscoverable: Bool = false

  func perform() async throws -> some IntentResult {
    KerbMemory.change { KerbMemory.draft = nil }
    WidgetCenter.shared.reloadTimelines(ofKind: KerbKind.quick)
    return .result()
  }
}

/// Saves the amount as a purchase in one category, for Kerb to pick up.
struct SaveSpendIntent: AppIntent {
  static var title: LocalizedStringResource = "Save the purchase"
  static var isDiscoverable: Bool = false

  @Parameter(title: "Category")
  var categoryPk: String

  @Parameter(title: "Name")
  var name: String

  init() {}
  init(_ category: KerbSnapshot.Category) {
    categoryPk = category.pk
    name = category.name
  }

  func perform() async throws -> some IntentResult {
    KerbMemory.change {
      let now = Date()
      guard let draft = KerbMemory.draft?.live(now) else { return }
      let action = KerbAction(id: draft.id, amount: draft.amount, categoryPk: categoryPk, at: now)
      // If it can't be saved the amount stays, rather than claim it was.
      guard KerbShared.live.add(action) else { return }
      KerbMemory.added = KerbAdded(id: draft.id, amount: draft.amount, name: name, at: now)
      KerbMemory.draft = nil
    }
    WidgetCenter.shared.reloadAllTimelines()
    return .result()
  }
}

/// Takes the purchase back and leaves its amount ready, since the usual slip
/// is the wrong category.
struct UndoSpendIntent: AppIntent {
  static var title: LocalizedStringResource = "Undo the purchase"
  static var isDiscoverable: Bool = false

  func perform() async throws -> some IntentResult {
    KerbMemory.change {
      guard let added = KerbMemory.added else { return }
      // Too late once Kerb has it: the widget then says so.
      guard KerbShared.live.removeAction(added.id) else { return }
      KerbMemory.added = nil
      KerbMemory.draft = KerbDraft.adding(added.amount, to: nil, now: Date())
    }
    WidgetCenter.shared.reloadAllTimelines()
    return .result()
  }
}

struct ShowFoodIntent: AppIntent {
  static var title: LocalizedStringResource = "Show eating out by week or month"
  static var isDiscoverable: Bool = false

  @Parameter(title: "By month")
  var month: Bool

  init() {}
  init(month: Bool) { self.month = month }

  func perform() async throws -> some IntentResult {
    KerbMemory.foodByMonth = month
    WidgetCenter.shared.reloadTimelines(ofKind: KerbKind.food)
    return .result()
  }
}

struct NextIdeaIntent: AppIntent {
  static var title: LocalizedStringResource = "Show another idea"
  static var isDiscoverable: Bool = false

  func perform() async throws -> some IntentResult {
    KerbMemory.change { KerbMemory.idea = (KerbMemory.idea + 1) % 10_000 }
    WidgetCenter.shared.reloadTimelines(ofKind: KerbKind.swap)
    return .result()
  }
}
