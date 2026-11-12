import UIKit
import UniformTypeIdentifiers

/// "Share → ClipBridge": saves the shared text for the app (IncomingTextStore)
/// and opens the app, which types it. Extensions can't keep a Bluetooth
/// connection or reach the pairing keys, so the app does the sending.
final class ShareViewController: UIViewController {
  private let label = UILabel()
  private let done = UIButton(type: .system)

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    label.text = "Sending to ClipBridge…"
    label.numberOfLines = 0
    label.textAlignment = .center
    label.font = .preferredFont(forTextStyle: .headline)
    done.setTitle("Done", for: .normal)
    done.isHidden = true
    done.addAction(UIAction { [weak self] _ in self?.finish() }, for: .touchUpInside)
    let stack = UIStackView(arrangedSubviews: [label, done])
    stack.axis = .vertical
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
    ])
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    Task { await handOff() }
  }

  @MainActor
  private func handOff() async {
    guard let text = await sharedText(), !text.isEmpty else {
      return show("There's no text to type in what you shared.")
    }
    guard text.utf8.count <= IncomingTextStore.maxBytes else {
      return show("That's too much text for ClipBridge to type.")
    }
    guard IncomingTextStore.put(text) else {
      return show("ClipBridge couldn't take the text. Open the app once, then try again.")
    }
    if await openApp() {
      finish()
    } else {
      show("Open ClipBridge to type it on your computer.")
    }
  }

  /// Plain text if the item has it (Notes, selected text in Safari), else a web
  /// page's address.
  private func sharedText() async -> String? {
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
      .flatMap { $0.attachments ?? [] }
    for type in [UTType.plainText, UTType.url] {
      for p in providers where p.hasItemConformingToTypeIdentifier(type.identifier) {
        let item = try? await p.loadItem(forTypeIdentifier: type.identifier)
        switch item {
        case let s as String: return s
        case let u as URL: return u.isFileURL ? try? String(contentsOf: u, encoding: .utf8) : u.absoluteString
        case let d as Data: return String(data: d, encoding: .utf8)
        default: continue
        }
      }
    }
    return nil
  }

  /// Extensions can't call `UIApplication.open` directly; the application is
  /// still in the responder chain, so call it through the Objective-C runtime.
  @MainActor
  private func openApp() async -> Bool {
    guard let url = URL(string: "clipbridge://type") else { return false }
    let selector = NSSelectorFromString("openURL:options:completionHandler:")
    var responder: UIResponder? = self
    while let r = responder {
      if let app = r as? UIApplication, let method = class_getInstanceMethod(type(of: app), selector) {
        typealias Open = @convention(c) (
          AnyObject, Selector, URL, [UIApplication.OpenExternalURLOptionsKey: Any],
          (@convention(block) (Bool) -> Void)?
        ) -> Void
        let open = unsafeBitCast(method_getImplementation(method), to: Open.self)
        return await withCheckedContinuation { done in
          open(app, selector, url, [:]) { ok in done.resume(returning: ok) }
        }
      }
      responder = r.next
    }
    return false
  }

  private func show(_ message: String) {
    label.text = message
    done.isHidden = false
  }

  private func finish() {
    extensionContext?.completeRequest(returningItems: nil)
  }
}
