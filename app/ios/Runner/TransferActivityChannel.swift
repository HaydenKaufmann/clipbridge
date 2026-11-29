import ActivityKit
import Flutter

/// Starts, updates and ends the transfer Live Activity (Dynamic Island and
/// Lock Screen) for Flutter over the clipbridge/live_activity channel; see
/// lib/live_activity/transfer_activity.dart. Below iOS 16.1, or with Live
/// Activities turned off, every call quietly does nothing.
final class TransferActivityChannel {
  static let shared = TransferActivityChannel()

  private var current: Any?

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "clipbridge/live_activity", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard #available(iOS 16.2, *), let self else { return result(nil) }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "start":
        self.start(dongle: args["dongle"] as? String ?? "your computer")
      case "update":
        self.update(progress: args["progress"] as? Double ?? 0, phase: "sending")
      case "end":
        self.end(phase: args["phase"] as? String ?? "sent")
      default:
        return result(FlutterMethodNotImplemented)
      }
      result(nil)
    }
  }

  @available(iOS 16.2, *)
  private var activity: Activity<TransferAttributes>? {
    get { current as? Activity<TransferAttributes> }
    set { current = newValue }
  }

  @available(iOS 16.2, *)
  private func start(dongle: String) {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
    // One at a time: a new send replaces whatever was showing.
    for old in Activity<TransferAttributes>.activities {
      Task { await old.end(nil, dismissalPolicy: .immediate) }
    }
    let state = TransferAttributes.ContentState(progress: 0, phase: "sending")
    activity = try? Activity.request(
      attributes: TransferAttributes(dongle: dongle),
      content: ActivityContent(state: state, staleDate: nil)
    )
  }

  @available(iOS 16.2, *)
  private func update(progress: Double, phase: String) {
    guard let activity else { return }
    let state = TransferAttributes.ContentState(progress: progress, phase: phase)
    Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
  }

  @available(iOS 16.2, *)
  private func end(phase: String) {
    guard let activity else { return }
    self.activity = nil
    let state = TransferAttributes.ContentState(progress: phase == "sent" ? 1 : 0, phase: phase)
    // Shows "Sent" for a few seconds, then goes.
    Task {
      await activity.end(
        ActivityContent(state: state, staleDate: nil),
        dismissalPolicy: .after(.now + 4)
      )
    }
  }
}
