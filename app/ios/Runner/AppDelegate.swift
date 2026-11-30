import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    IncomingText.shared.attach(engineBridge.applicationRegistrar.messenger())
    TransferActivityChannel.shared.attach(engineBridge.applicationRegistrar.messenger())
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IncomingFile") {
      IncomingFile.shared.attach(registrar)
    }
  }
}

/// A `.clipbridge` file iOS opened in the app, from Files, Mail or AirDrop.
/// It's read here (they're small JSON) and held until Flutter takes the text
/// over the clipbridge/file channel; see lib/share/share_files.dart.
final class IncomingFile: NSObject, FlutterSceneLifeCycleDelegate {
  static let shared = IncomingFile()

  /// Matches maxBundleBytes on the Flutter side.
  private static let maxBytes = 4 * 1024 * 1024

  private var pending: String?
  private var channel: FlutterMethodChannel?

  func attach(_ registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "clipbridge/file", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "take" else { return result(FlutterMethodNotImplemented) }
      let text = self?.pending
      self?.pending = nil
      result(text)
    }
    self.channel = channel
    registrar.addSceneDelegate(self)
  }

  // A cold launch from a file.
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    return take(connectionOptions?.urlContexts ?? [])
  }

  // A file opened while the app is running.
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    return take(URLContexts)
  }

  private func take(_ contexts: Set<UIOpenURLContext>) -> Bool {
    guard let url = contexts.map(\.url).first(where: { $0.isFileURL }) else { return false }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard
      let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      size <= IncomingFile.maxBytes,
      let data = try? Data(contentsOf: url),
      let text = String(data: data, encoding: .utf8)
    else { return false }
    // Files opened from Mail land in the app's Inbox: don't keep them.
    if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
    pending = text
    channel?.invokeMethod("available", arguments: nil)
    return true
  }
}
