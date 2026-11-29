import ActivityKit
import Foundation

/// What the Dynamic Island and Lock Screen show while ClipBridge sends to a
/// dongle. Compiled into the app (which starts and updates the activity) and
/// the TransferActivity widget extension (which draws it).
@available(iOS 16.1, *)
struct TransferAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// 0...1 while sending.
    var progress: Double
    /// "sending", "sent" or "stopped".
    var phase: String
  }

  /// The dongle's name, e.g. "Work Mac".
  var dongle: String
}
