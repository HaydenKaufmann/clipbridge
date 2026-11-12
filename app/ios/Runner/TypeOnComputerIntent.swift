import AppIntents

/// "Type on computer": for Shortcuts, Siri and the Action Button. It opens the
/// app, which connects to the dongle and types the text (see IncomingText).
@available(iOS 16.0, *)
struct TypeOnComputerIntent: AppIntent {
  static var title: LocalizedStringResource = "Type on computer"
  static var description = IntentDescription(
    "Types text on the computer your ClipBridge dongle is plugged into.")
  static var openAppWhenRun = true

  @Parameter(
    title: "Text",
    inputOptions: String.IntentInputOptions(multiline: true),
    requestValueDialog: "What should ClipBridge type?")
  var text: String

  static var parameterSummary: some ParameterSummary {
    Summary("Type \(\.$text) on computer")
  }

  @MainActor
  func perform() async throws -> some IntentResult {
    IncomingText.shared.deliver(text)
    return .result()
  }
}

@available(iOS 16.0, *)
struct ClipBridgeShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: TypeOnComputerIntent(),
      phrases: [
        "Type on computer with \(.applicationName)",
        "Type on my computer with \(.applicationName)",
      ],
      shortTitle: "Type on computer",
      systemImageName: "keyboard")
  }
}
