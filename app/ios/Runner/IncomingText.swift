import Flutter

/// Text to type that came from outside the app: the share extension (through
/// `IncomingTextStore`) or the "Type on computer" intent. Flutter takes it over
/// the clipbridge/incoming channel. Nothing here logs it or keeps it once taken.
final class IncomingText {
  static let shared = IncomingText()

  private var pending: String?
  private var channel: FlutterMethodChannel?

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "clipbridge/incoming", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "take" else { return result(FlutterMethodNotImplemented) }
      result(self?.take())
    }
    self.channel = channel
  }

  /// From the intent, which runs in the app: keep the text and tell Flutter.
  /// On a cold launch Flutter isn't listening yet and takes it when it starts.
  func deliver(_ text: String) {
    pending = text
    channel?.invokeMethod("available", arguments: nil)
  }

  private func take() -> String? {
    if let text = pending {
      pending = nil
      return text
    }
    return IncomingTextStore.take()
  }
}
