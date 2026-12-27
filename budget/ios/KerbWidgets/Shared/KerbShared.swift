import Foundation
#if canImport(Security)
import Security
#endif

/// Somewhere the app and its widgets can both read and write.
protocol KerbChannel {
  var name: String { get }
  func read(_ key: String) -> Data?
  @discardableResult func write(_ key: String, _ data: Data) -> Bool
  /// True when there was something to remove.
  @discardableResult func remove(_ key: String) -> Bool
  func keys(prefix: String) -> [String]
}

/// What Kerb and its widgets share. Signing the app on the phone can rename
/// or drop the app group, so nothing here assumes it is there: the snapshot is
/// kept in every channel that works, and anything the widget writes goes where
/// it read the newest snapshot, which the app is then known to reach.
///
/// Both sides can write at once. Nothing is read, changed and written back:
/// each purchase waiting to be saved is an item of its own, so adding one and
/// removing another can't undo each other and no lock is needed.
struct KerbShared {
  let channels: [KerbChannel]

  private static let snapshotKey = "snapshot"
  private static let tapsKey = "applepay"
  private static let action = "action."

  var status: String { channels.first?.name ?? "none" }

  // MARK: Written by the app

  /// False when what the widgets show would not change.
  func save(snapshot json: String) -> Bool {
    let data = Data(json.utf8)
    let news = KerbShared.content(data)
    var changed = false
    for channel in channels {
      let old = channel.read(KerbShared.snapshotKey)
      // Saved even when only the time differs, so "as of" stays true.
      if old != data { channel.write(KerbShared.snapshotKey, data) }
      if old.flatMap(KerbShared.content) != news { changed = true }
    }
    return changed
  }

  func save(applePay spends: [KerbSpend]) {
    let data = KerbTaps.encode(spends)
    for channel in channels where channel.read(KerbShared.tapsKey) != data {
      channel.write(KerbShared.tapsKey, data)
    }
  }

  private static func content(_ data: Data) -> Data? {
    guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
    root["generatedAt"] = nil
    return try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
  }

  // MARK: Read by the widgets

  /// The newest snapshot, and the channel it came from.
  private func newest() -> (KerbSnapshot, KerbChannel)? {
    var best: (KerbSnapshot, KerbChannel)?
    for channel in channels {
      guard let data = channel.read(KerbShared.snapshotKey), let found = KerbSnapshot(json: data) else { continue }
      if let b = best, b.0.generatedAt >= found.generatedAt { continue }
      best = (found, channel)
    }
    return best
  }

  var snapshot: KerbSnapshot? { newest()?.0 }

  /// Payments Kerb hasn't saved yet, for taking off what the widgets show.
  func spends(_ snapshot: KerbSnapshot?) -> [KerbSpend] {
    let food = Set((snapshot?.categories ?? []).filter(\.food).map(\.pk))
    var cash = snapshot?.cashOut ?? 0
    let added = pending().map { action -> KerbSpend in
      let counted = min(cash, action.amount)
      cash -= counted
      return KerbSpend(amount: action.amount, at: action.at, food: food.contains(action.categoryPk), counted: counted)
    }
    return KerbTaps.decode(newest()?.1.read(KerbShared.tapsKey)) + added
  }

  // MARK: Purchases waiting for Kerb

  /// Oldest first. Nothing is removed.
  func pending() -> [KerbAction] {
    var found = [String: KerbAction]()
    for channel in channels {
      for key in channel.keys(prefix: KerbShared.action) {
        if let action = channel.read(key).flatMap(KerbAction.init(json:)) { found[action.id] = action }
      }
    }
    return found.values.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
  }

  /// False when it could not be saved, so the widget must not claim it was.
  func add(_ action: KerbAction) -> Bool {
    newest()?.1.write(KerbShared.action + action.id, Data(action.json.utf8)) ?? false
  }

  /// True when it was still waiting.
  @discardableResult
  func removeAction(_ id: String) -> Bool {
    channels.reduce(false) { $1.remove(KerbShared.action + id) || $0 }
  }
}

/// A folder of small files, one per key.
struct KerbFolder: KerbChannel {
  let name = "group"
  let folder: URL

  init?(_ folder: URL) {
    self.folder = folder
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
  }

  private func file(_ key: String) -> URL { folder.appendingPathComponent(key + ".json") }

  func read(_ key: String) -> Data? { try? Data(contentsOf: file(key)) }

  func write(_ key: String, _ data: Data) -> Bool {
    #if os(iOS)
    // Readable on the lock screen once the phone has been unlocked.
    let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    #else
    let options: Data.WritingOptions = [.atomic]
    #endif
    return (try? data.write(to: file(key), options: options)) != nil
  }

  func remove(_ key: String) -> Bool {
    (try? FileManager.default.removeItem(at: file(key))) != nil
  }

  func keys(prefix: String) -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.compactMap { $0.hasPrefix(prefix) && $0.hasSuffix(".json") ? String($0.dropLast(5)) : nil }
  }
}

#if canImport(Security)
/// Keychain items in a group both the app and the widgets were signed for.
struct KerbKeychain: KerbChannel {
  let name = "keychain"
  private let group: String
  private static let service = "dev.omarm.kerb.shared"

  /// Nil unless something can really be written there and read back.
  init?(group: String) {
    self.group = group
    let probe = Data("1".utf8)
    guard write("probe", probe), read("probe") == probe else { return nil }
  }

  private func query(_ key: String?) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: KerbKeychain.service,
      kSecAttrAccessGroup as String: group,
    ]
    if let key { query[kSecAttrAccount as String] = key }
    return query
  }

  func read(_ key: String) -> Data? {
    var query = self.query(key)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    return SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
  }

  func write(_ key: String, _ data: Data) -> Bool {
    let new = [kSecValueData as String: data] as CFDictionary
    let status = SecItemUpdate(query(key) as CFDictionary, new)
    if status != errSecItemNotFound { return status == errSecSuccess }
    var item = query(key)
    item[kSecValueData as String] = data
    item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    let added = SecItemAdd(item as CFDictionary, nil)
    // The other side added it in between.
    return added == errSecSuccess
      || (added == errSecDuplicateItem && SecItemUpdate(query(key) as CFDictionary, new) == errSecSuccess)
  }

  func remove(_ key: String) -> Bool {
    SecItemDelete(query(key) as CFDictionary) == errSecSuccess
  }

  func keys(prefix: String) -> [String] {
    var query = self.query(nil)
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitAll
    var out: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
          let items = out as? [[String: Any]] else { return [] }
    return items.compactMap { $0[kSecAttrAccount as String] as? String }.filter { $0.hasPrefix(prefix) }
  }
}
#endif

/// What this copy of Kerb was signed to share, read from the provisioning
/// profile inside it.
struct KerbProfile {
  static let ownGroup = "group.dev.omarm.kerb"

  var groups: [String]
  var keychainGroups: [String]

  /// [data] is a signed file with a property list in the middle.
  init(_ data: Data?) {
    var granted: [String] = []
    var prefix: String?
    if let data, let start = data.range(of: Data("<plist".utf8)),
       let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
       let plist = (try? PropertyListSerialization.propertyList(
         from: data.subdata(in: start.lowerBound..<end.upperBound), options: [], format: nil)) as? [String: Any] {
      let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
      granted = (entitlements["com.apple.security.application-groups"] as? [String] ?? [])
        .filter { !$0.contains("*") }.sorted()
      prefix = (plist["ApplicationIdentifierPrefix"] as? [String])?.first
        ?? entitlements["com.apple.developer.team-identifier"] as? String
    }
    // Both sides must land on the same group, so the order is fixed.
    var order = granted.filter { $0.lowercased().contains("kerb") }
    order.append(KerbProfile.ownGroup)
    order += granted
    var seen = Set<String>()
    groups = order.filter { seen.insert($0).inserted }
    keychainGroups = prefix.map { ["\($0).dev.omarm.kerb.shared"] } ?? []
  }

  /// This bundle's own profile, or for a widget the one of the app around it.
  static func current() -> KerbProfile {
    let bundle = Bundle.main.bundleURL
    let places = [bundle, bundle.deletingLastPathComponent().deletingLastPathComponent()]
    let data = places.lazy.compactMap {
      try? Data(contentsOf: $0.appendingPathComponent("embedded.mobileprovision"))
    }.first
    return KerbProfile(data)
  }
}

extension KerbShared {
  /// Worked out each time: before the phone is first unlocked nothing may be
  /// reachable yet, and that must not stick.
  static var live: KerbShared {
    let profile = KerbProfile.current()
    var channels = [KerbChannel]()
    #if !os(Linux)
    if let folder = profile.groups.lazy.compactMap({
      FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
    }).first.flatMap({ KerbFolder($0.appendingPathComponent("Kerb", isDirectory: true)) }) {
      channels.append(folder)
    }
    #endif
    #if canImport(Security)
    if let keychain = profile.keychainGroups.lazy.compactMap({ KerbKeychain(group: $0) }).first {
      channels.append(keychain)
    }
    #endif
    return KerbShared(channels: channels)
  }
}
