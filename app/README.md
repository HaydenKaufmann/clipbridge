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
├── main.dart                     ProviderScope + MaterialApp (light/dark), font licences
├── theme/
│   └── cb_theme.dart             splash palette, Silkscreen + JetBrains Mono, component styles
├── splash/                       Game of Life launch animation
├── screens/
│   ├── app_shell.dart            bottom tabs (CLIPBOARD / LIBRARY / REMOTE / DONGLE)
│   ├── clipboard_screen.dart     status card, search, history, send / get clipboard, compose
│   ├── library_screen.dart       categories, saved items, Face ID lock for sensitive ones
│   ├── library_editor.dart       item editor (text / shortcut / macro steps), category sheet
│   ├── remote_screen.dart        trackpad, mouse buttons, live keyboard, modifier/special-key bar
│   └── dongle_screen.dart        your dongles, connection, pairing, recent activity, log
├── widgets/
│   ├── cb_widgets.dart           header, square buttons, help sheet, search field, dot grid
│   ├── dongle_list.dart          paired dongles: switch, rename, forget, pair another
│   ├── key_picker.dart           modifier + key picker (⌘⇧4)
│   ├── status_card.dart          connection summary on the Clipboard tab
│   ├── walkthrough.dart          first-run "getting started" cards
│   └── pairing_flow.dart         the pairing dialogs (instructions → code → BOOT confirm)
├── state/
│   ├── dongle_controller.dart    scan, connect, switch dongles, restore pairing, send, progress
│   ├── history_controller.dart   app database, history list + search; save-then-send
│   └── library_controller.dart   library list + search, run items, unlocked categories, Face ID
├── data/
│   └── app_database.dart         encrypted SQLite (SQLCipher): schema, upgrades, old-file import
├── library/
│   ├── library_item.dart         Category and LibraryItem models
│   ├── macro_step.dart           text / key / wait steps, JSON, key names and labels
│   ├── macro_runner.dart         compiles steps into input batches with pauses
│   └── library_repository.dart   categories and items, FTS5 search
├── ble/
│   ├── clipbridge_device.dart    GATT wrapper: ordered send queue, single-write vs chunked,
│   │                             replay resync, status/pairing parsing, error messages
│   ├── clipboard_reply.dart      reassembles and opens the computer's clipboard reply
│   ├── clipbridge_uuids.dart     service and characteristic UUIDs
│   └── known_dongle.dart         paired dongles and their names; which one to connect to
├── pairing/
│   └── pairing_session.dart      app side of commit/reveal pairing
├── crypto/
│   ├── clipbridge_crypto.dart    X25519, commitment, code, HKDF, AES-GCM, payload encoding
│   └── key_store.dart            app key pair, pairings, dongle list, chosen dongle (Keychain)
├── history/
│   ├── clip_entry.dart           model
│   └── history_repository.dart   upsert, prune, FTS5 search
├── media/
│   └── image_prep.dart           resize to ≤1920 px; PNG if ≤1.5 MB, else JPEG q85
└── remote/
    ├── input_ops.dart            HID keycodes/modifiers, InputBatch encoder (x-cb/input)
    └── remote_input.dart         motion accumulation, 16 ms frames, no backlog
```

## Tests

| File | Covers |
|---|---|
| `test/crypto_test.dart` | every crypto step against `tools/test_vectors.json` (shared with the firmware), both directions |
| `test/clipboard_reply_test.dart` | joining reply parts, missing parts, error frames, request-id check |
| `test/app_database_test.dart` | importing the old unencrypted file, schema 1 → 2 upgrade (pins become library items), raw-key format |
| `test/app_shell_test.dart` | walkthrough first run vs returning, tab switching, help sheets |
| `test/history_repository_test.dart` | dedupe, recency order, prefix/accent-insensitive search, FTS cleanup on delete, clear (runs on desktop SQLite via `sqflite_common_ffi`) |
| `test/known_dongle_test.dart` | choosing which dongle to connect to, name cleaning (20-byte limit), list JSON |
| `test/library_test.dart` | step JSON and labels, macro compilation and running, library repository and search |
| `test/image_prep_test.dart` | small PNGs pass through; large photos become 1920-px JPEGs |
| `test/status_card_test.dart` | what the status card says for every connection state |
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
