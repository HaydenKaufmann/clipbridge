# ClipBridge app

The Flutter phone app: finds and pairs with the dongle, sends your clipboard (text and
images) end-to-end encrypted, keeps a searchable history, and turns the phone into a
trackpad and keyboard for the computer.

- Flutter 3 / Dart 3, tested on iOS 26 (iPhone 16 Pro). Android permissions are declared but
  the app hasn't been run on Android.
- Key packages: `flutter_blue_plus` 2.x (BLE), `flutter_riverpod` 3.x (state),
  `cryptography` (X25519, HKDF, AES-GCM), `flutter_secure_storage` (Keychain), `sqflite`
  (history with FTS5), `pasteboard` (clipboard images), `image` (JPEG encoding).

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
├── main.dart                     ProviderScope + MaterialApp (light/dark)
├── screens/
│   ├── home_screen.dart          connection banner, search, history list, Send clipboard, compose
│   ├── remote_screen.dart        trackpad, mouse buttons, live keyboard, modifier/special-key bar
│   └── device_screen.dart        status, Pair / Forget, Clear history, ping, log
├── widgets/
│   └── pairing_flow.dart         the pairing dialogs (instructions → code → BOOT confirm)
├── state/
│   ├── dongle_controller.dart    scan, connect, reconnect, restore pairing, send, progress (Riverpod)
│   └── history_controller.dart   history list + search query; save-then-send
├── ble/
│   ├── clipbridge_device.dart    GATT wrapper: ordered send queue, single-write vs chunked,
│   │                             replay resync, status/pairing parsing, error messages
│   └── clipbridge_uuids.dart     service and characteristic UUIDs
├── pairing/
│   └── pairing_session.dart      app side of commit/reveal pairing
├── crypto/
│   ├── clipbridge_crypto.dart    X25519, commitment, code, HKDF, AES-GCM, payload encoding
│   └── key_store.dart            app key pair, paired dongles, last dongle id (Keychain)
├── history/
│   ├── clip_entry.dart           model
│   └── history_repository.dart   encrypted SQLite (SQLCipher), FTS5 triggers, upsert, prune, search, old-file import
├── media/
│   └── image_prep.dart           resize to ≤1920 px; PNG if ≤1.5 MB, else JPEG q85
└── remote/
    ├── input_ops.dart            HID keycodes/modifiers, InputBatch encoder (x-cb/input)
    └── remote_input.dart         motion accumulation, 16 ms frames, no backlog
```

## Tests

| File | Covers |
|---|---|
| `test/crypto_test.dart` | every crypto step against `tools/test_vectors.json` (shared with the firmware) |
| `test/history_repository_test.dart` | dedupe, pin ordering, prefix/accent-insensitive search, FTS cleanup on delete, clear, importing the old unencrypted file (runs on desktop SQLite via `sqflite_common_ffi`) |
| `test/image_prep_test.dart` | small PNGs pass through; large photos become 1920-px JPEGs |
| `test/input_ops_test.dart` | byte-exact encoding of KEY / CHAR / MOUSE / TEXT ops |
| `test/widget_test.dart` | UUIDs and Device Status parsing |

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
