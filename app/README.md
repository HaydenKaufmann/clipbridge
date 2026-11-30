# ClipBridge app

The Flutter phone app: finds and pairs with the dongle, sends your clipboard (text and
images) end-to-end encrypted, keeps a searchable history, and turns the phone into a
trackpad and keyboard for the computer. Around that sits an iPhone-style home screen of
apps and widgets, a Library of snippets and macros, a signed extension Store, and an
optional AI chat.

- Flutter 3 / Dart 3, tested on iOS 26 (iPhone 16 Pro). Android permissions are declared but
  the app hasn't been run on Android.
- Key packages: `flutter_blue_plus` 2.x (BLE), `flutter_riverpod` 3.x (state),
  `cryptography` (X25519, HKDF, AES-GCM), `flutter_secure_storage` (Keychain),
  `sqflite_sqlcipher` (encrypted history and library with FTS5), `flutter_js` (sandboxed
  extension scripts), `local_auth` (Face ID), `pasteboard` (clipboard images), `image`
  (JPEG encoding).

Setup, signing and installing are covered in
[docs/getting-started.md](../docs/getting-started.md#3-build-and-install-the-app).

## Build, test, install

```bash
flutter pub get
flutter analyze
flutter test
flutter build ios --release
xcrun devicectl device install app --device <identifier> build/ios/iphoneos/Runner.app
```

## Source map

```
lib/
├── main.dart          ProviderScope + MaterialApp, theme, font licences
├── screens/           AppRoot (welcome → home), Dongles, firmware update, Library editor
├── home/              the home screen: 4×6 grid model and edits, wiggle mode, hold menu,
│                      add sheet, page overview, search, Settings, the built-in apps' widgets
├── workspace/         the layout format: Layout → pages → sections → blocks (model.dart),
│   ├── modules/       every kind of block (trackpad, key bar, live keyboard, history, buttons…)
│   └── edit/          edit mode, home screen list, theme picker
├── state/             Riverpod controllers: dongle connection, history, library, layouts, theme
├── ble/               ClipBridgeDevice (GATT wrapper, ordered send queue, chunking, replay
│                      resync), UUIDs, known dongles, version handshake
├── pairing/           app side of commit/reveal pairing
├── crypto/            X25519, HKDF, AES-GCM (mirrors firmware/main/cb_crypto.c), Keychain store
├── data/  history/    encrypted SQLite (SQLCipher) with FTS5 search; clipboard history
├── library/           snippets, shortcuts and macros; macro runner; DuckyScript import/export
├── remote/            HID keycodes, input batch encoder, trackpad motion frames
├── firmware/          signed .cbfw images and the BLE update protocol
├── store/             signed extension catalogue, manifests and their JSON Schema, Store app
├── scripts/           extension JavaScript in a sandbox, and the `cb` API it gets
├── commands/          running commands on the computer through the agent, and their reports
├── ai/                Chat: Claude and OpenRouter providers, artifacts, approved read tools
├── share/             .clipbridge bundles: export, import review, the Share app
├── welcome/           first-run tour and one-off hints
├── live_activity/     transfer progress in the Dynamic Island
├── media/             image resizing before sending
├── splash/            Game of Life launch animation
├── theme/             CbTheme built from a ThemeSpec; built-in presets
└── widgets/           shared widgets: header, pairing flow, status card, key picker
```

Native iOS code is in `ios/`: the share extension (`ShareExtension/`), the Live Activity
(`TransferActivity/`) and the App Group code they share (`Shared/`).

## Tests

About 490 tests in `test/`, run with `flutter test` (CI runs the JavaScript ones on macOS).

| Area | Files |
|---|---|
| Crypto and protocol | `crypto_test` (every step against `tools/test_vectors.json`, shared with the firmware), `input_ops_test`, `clipboard_reply_test`, `device_status_test` (UUIDs, Device Status), `dongle_version_test`, `firmware_test` |
| Storage | `app_database_test` (schema upgrades, old-file import), `history_repository_test`, `library_test`, `layout_store_test`, `fresh_install_test` |
| Home screen and layouts | `home_model_test`, `layout_edits_test`, `layout_io_test`, `workspace_model_test`, `edit_mode_test`, `tile_menu_test`, `block_page_test` |
| Extensions, scripts, commands | `extensions_test`, `extension_schema_test`, `catalogue_test`, `script_engine_test`, `scripts_test`, `commands_test`, `agent_script_test` |
| AI chat | `ai_test` (SSE parsing from recorded streams, cost maths), `ai_artifacts_test`, `context_tools_test`, `chat_ui_test` |
| Screens | widget tests for pairing, welcome, walkthrough, status card, Library tile, share import, transfer activity, and more |
| Accessibility | `accessibility_test`: tap-target size, labels and contrast on every page and sheet |

`test/support/` holds fakes and fixtures (an in-memory layout store, a recorded catalogue,
sample extensions).

## Notes

- **Ordering**: every send (clipboard or input) goes through one queue in `ClipBridgeDevice`,
  so message counters reach the dongle in order. A long image transfer therefore briefly
  delays trackpad input.
- **Counter**: the app doesn't store a counter. It reads the dongle's last accepted value
  after connecting and continues from there; on a replay error it resyncs once and retries.
- **Licensing**: `flutter_blue_plus` 2.x requires declaring a licence; the app passes
  `License.nonprofit`. Commercial use needs a paid FlutterBluePlus licence.
- **iOS paste prompt**: allow it permanently in Settings → Apps → ClipBridge → Paste from
  Other Apps.
