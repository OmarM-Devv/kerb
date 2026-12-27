import Flutter
import Foundation
import UIKit
import WidgetKit

/// The app's side of the iPhone widgets (see KerbWidgets/): saves what Dart
/// wants them to show, and hands back purchases added on them.
enum KerbWidgetChannel {
  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "KerbWidgetChannel") else { return }
    let channel = FlutterMethodChannel(name: "dev.omarm.kerb/widgets", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "save":
        if let json = call.arguments as? String, KerbShared.live.save(snapshot: json) { reload() }
        result(nil)
      case "pending":
        result(KerbShared.live.pending().map(\.json))
      case "clear":
        if let id = call.arguments as? String, KerbShared.live.removeAction(id) { reload() }
        result(nil)
      case "status":
        result(KerbShared.live.status)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    KerbOpen.follow = { UIApplication.shared.open($0) }
  }

  /// Called with every Apple Pay tap still waiting for Dart, whenever that
  /// list changes, so the widgets count a payment made while Kerb is closed.
  /// [pence] and [normalise] are the queue's own.
  static func applePayChanged(_ entries: [[String: String]], pence: (String) -> Int?, normalise: (String) -> String) {
    let food = UserDefaults.standard.dictionary(forKey: "kerb.foodSnapshot")
    let brands = food?["brands"] as? [String] ?? [], names = food?["names"] as? [String] ?? []
    let not = food?["not"] as? [String] ?? []
    var spends = [KerbSpend](), last = [String: Date]()
    for entry in entries {
      guard let at = KerbDates.instant(entry["timestamp"]), let amount = pence(entry["amount"] ?? "") else { continue }
      let key = normalise(entry["merchant"] ?? "")
      // The same payment sent twice, as the queue itself judges it.
      if let before = last["\(key):\(amount)"], abs(at.timeIntervalSince(before)) <= 120 { continue }
      last["\(key):\(amount)"] = at
      let isFood = !key.isEmpty && !not.contains(key) && (names.contains(key) || brands.contains { " \(key) ".contains(" \($0) ") })
      spends.append(KerbSpend(amount: amount, at: at, food: isFood))
    }
    KerbShared.live.save(applePay: spends)
    reload()
  }

  static func reload() {
    if #available(iOS 14.0, *) { WidgetCenter.shared.reloadAllTimelines() }
  }
}
