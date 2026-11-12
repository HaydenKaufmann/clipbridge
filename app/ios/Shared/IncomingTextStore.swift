import Foundation

/// Hands shared text from the share extension to the app through the App Group
/// container. There is one slot, so the latest share wins, and text older than
/// `maxAge` is dropped so a share the app never picked up isn't typed much later.
enum IncomingTextStore {
  static let maxAge: TimeInterval = 5 * 60
  static let maxBytes = 1 << 20

  private static var fileURL: URL? {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "ClipBridgeAppGroup") as? String,
      let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    else { return nil }
    return dir.appendingPathComponent("incoming-text")
  }

  static func put(_ text: String) -> Bool {
    guard let url = fileURL else { return false }
    do {
      try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
      return true
    } catch {
      return false
    }
  }

  /// The waiting text, if any; the slot is emptied either way.
  static func take() -> String? {
    guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
    let written = try? url.resourceValues(forKeys: [.contentModificationDateKey])
      .contentModificationDate
    try? FileManager.default.removeItem(at: url)
    guard let written, -written.timeIntervalSinceNow < maxAge else { return nil }
    return String(data: data, encoding: .utf8)
  }
}
