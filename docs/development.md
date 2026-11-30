# Development

How to work on ClipBridge: tests, the shared test vectors, debugging each piece, and how to
extend the protocol without breaking the other two components.

- [Repository conventions](#repository-conventions)
- [CI and code quality](#ci-and-code-quality)
- [Releases](#releases)
- [Running the tests](#running-the-tests)
- [Shared test vectors](#shared-test-vectors)
- [Debugging](#debugging)
- [Extending ClipBridge](#extending-clipbridge)
- [Build quirks](#build-quirks)

## Repository conventions

- **Three components, one protocol.** `firmware/main/cb_protocol.h` is the source of truth
  for wire constants. Each constant has a twin in the app (`app/lib/ble/clipbridge_device.dart`,
  `app/lib/remote/input_ops.dart`, `app/lib/crypto/clipbridge_crypto.dart`) and, for the agent
  link, in `agent/src/protocol.rs`. [protocol.md](protocol.md) documents them all — update it
  in the same change.
- **Big-endian** for every multi-byte integer on the wire.
- **Git**: work on a branch, fast-forward `main` when it's tested end to end on hardware and
  CI is green. Commits use the GitHub no-reply address configured in this repo's `.git/config`.
- **Formatting-only commits** are listed in `.git-blame-ignore-revs` so `git blame` skips
  them (GitHub does this automatically; locally run
  `git config blame.ignoreRevsFile .git-blame-ignore-revs`).
- **Comments** explain *why*, not what; match the density of the file you're in.

## CI and code quality

Every push to `main` and every pull request runs [`.github/workflows/ci.yml`](../.github/workflows/ci.yml):

| Job | Checks |
|---|---|
| **App** | `dart format` (100 columns), `flutter analyze --fatal-infos` with strict casts/inference/raw types and async-safety lints, `flutter test --coverage` (coverage uploaded as an artifact) |
| **Agent** ×3 | on Ubuntu, macOS and Windows: `cargo fmt --check`, `cargo clippy -D warnings`, `cargo test`, release build |
| **Firmware** | ESP-IDF 5.5.1 build for esp32s3 in Espressif's CI image; our code compiles with `-Werror -Wextra`; the binaries are uploaded as an artifact |
| **Firmware unit tests** ×2 | the hardware-free firmware modules built for the host with GCC and Clang, AddressSanitizer + UBSan, run with `ctest` (see [Firmware unit tests](#firmware-unit-tests)) |
| **Firmware lint** | `clang-format` 23.1.3 (pinned via pip, so local and CI agree) against [`firmware/.clang-format`](../firmware/.clang-format); `cppcheck` with warning/style/performance/portability checks |
| **Protocol** | [`tools/check_vectors.py`](../tools/check_vectors.py): the JSON vectors match a fresh run of the reference, and the firmware self-test hard-codes the same values |

Run the same checks locally before pushing:

```bash
tools/check-all.sh          # everything; prints ok/FAIL per check
tools/check-all.sh --fix    # run the formatters first
```

Set `PYTHON=` to a Python that has `cryptography` installed. To match CI's formatter exactly,
`pip install clang-format==23.1.3`.

**Lint policy.** Findings are fixed rather than silenced. The few exceptions are written down
next to the suppression: [`firmware/cppcheck-suppressions.txt`](../firmware/cppcheck-suppressions.txt)
(callback signatures fixed by ESP-IDF/TinyUSB), and `unawaited(...)` in the app marks the
places where a future is deliberately not awaited (UI callbacks, haptics, timers).

## Releases

Pushing a tag `vX.Y.Z` runs [`.github/workflows/release.yml`](../.github/workflows/release.yml),
which builds and publishes a GitHub Release with:

- `clipbridge-firmware-vX.Y.Z.zip`: bootloader, partition table, app binary, `flash_args`
  and flashing instructions. The firmware reports the tag as its version.
- `clipbridge-vX.Y.Z.cbfw`: the same app binary, signed for updates from the iPhone app
  ([below](#firmware-updates)). Only if the `OTA_SIGNING_KEY` secret is set.
- `clipbridge-agent-vX.Y.Z-<target>.tar.gz` / `.zip`: the agent for `aarch64-apple-darwin`,
  `x86_64-apple-darwin`, `x86_64-unknown-linux-gnu` and `x86_64-pc-windows-msvc`.
- `clipbridge-agent-<os>-<arch>`, `SHA256SUMS`, `install.sh` and `install.ps1`: the plain
  binaries and the one-line installers that download them (what Computer Setup types).
  Installers use `releases/latest`, so a new release updates everyone who reinstalls.

```bash
git tag -a v0.1.0 -m "ClipBridge 0.1.0"
git push origin v0.1.0
```

The app isn't part of the release; it needs your own signing (see
[getting-started.md](getting-started.md#3-build-and-install-the-app)).

## Firmware updates

The app installs signed `.cbfw` files over Bluetooth ([protocol](protocol.md#firmware-update),
[key handling](security.md#firmware-updates)). Everything goes through
[`tools/ota_sign.py`](../tools/ota_sign.py):

```bash
tools/ota_sign.py keygen    # once: ~/.clipbridge/ota-signing-key.pem + firmware/main/ota_key.c
tools/ota_sign.py sign ~/esp/builds/clipbridge/clipbridge.bin -o clipbridge-dev.cbfw
tools/ota_sign.py verify clipbridge-dev.cbfw
```

`sign` reads the version from the image (`git describe`) and the security version from
`CB_SECURITY_VERSION` in [`firmware/main/ota_core.h`](../firmware/main/ota_core.h). The key
comes from `--key`, `$CLIPBRIDGE_OTA_KEY` or `~/.clipbridge/ota-signing-key.pem`, never from
inside the repository. Commit the regenerated `ota_key.c`, never the PEM.

Getting a `.cbfw` to the app, any of:

- **Open file**: AirDrop or save it to Files on the phone, then *update firmware → open .cbfw
  file*. Handy while developing.
- **Bundled**: copy it into `app/assets/firmware/` before `flutter build ios`. The app offers
  the last one by file name. `.cbfw` files there are git-ignored.
- **GitHub Release**: the app fetches the `.cbfw` attached to the latest release. Releases of
  a private repository aren't visible to it.

For releases, add the repository secret once: **Settings → Secrets and variables → Actions →
New repository secret**, name `OTA_SIGNING_KEY`, value the whole PEM file.

Bump `CB_SECURITY_VERSION` in a release that fixes a security bug; dongles then refuse
older images.

**Testing an update** on a dongle: build, sign, open the `.cbfw` in the app, install, and
watch `./flash.sh monitor`. The log shows `receiving …`, `verified and set to boot`, the
restart, then `new firmware passed its self-check and is kept`. To see a rollback, sign a
build whose `app_main` returns before `ota_confirm_boot()`: it boots once, isn't confirmed,
and the next reset goes back to the previous image. Don't test with eFuse settings: Secure
Boot, flash encryption and eFuse anti-rollback are deliberately off.

## Running the tests

| Component | Command | What it covers |
|---|---|---|
| App | `cd app && flutter analyze && flutter test` | crypto vs. shared vectors, history repository (SQLite + FTS5 via `sqflite_common_ffi`), image preparation, input op encoding, status parsing — 14 tests |
| Agent | `cd agent && cargo clippy --all-targets && cargo test` | `#CB1` line parsing and formatting — 4 tests |
| Agent, clipboard | `cd agent && cargo test -- --ignored` | writes a real image to the system clipboard and reads it back (**replaces your clipboard**) |
| Firmware, host | `cmake -S firmware/host_test -B build/host_test && cmake --build build/host_test && ctest --test-dir build/host_test` | router (dongle names, clipboard requests), chunked transfers, pairing state machine, both message counters, crypto — 93 tests under ASan + UBSan |
| Firmware, device | `./flash.sh` and read the console | boot-time crypto self-test against the shared vectors |
| End to end | phone + dongle + computer | pairing, short text, long text, image, no-agent fallback, trackpad, typing |

### Firmware unit tests

The firmware's decision-making code doesn't touch hardware, so it's split into modules that
also compile on a laptop and are tested there with [Unity](https://github.com/ThrowTheSwitch/Unity):

| Module | On the dongle it's wrapped by | Tested in |
|---|---|---|
| `router.c`: payload parsing, routing rules, input ops | `main.c` (decrypt, status) | `test_router.c` |
| `transfer_core.c`: START/chunk/END/CANCEL state machine | `transfer.c` (PSRAM, worker task) | `test_transfer.c` |
| `pairing_core.c`: commit/reveal, BOOT timing, timeouts, replay counter, LED pattern | `pairing.c` (lock, NVS, GPIO, task) | `test_pairing.c` |
| `version_info.c`: the Version characteristic's encoding | `ble_clipboard.c` | `test_version.c` |
| `cb_crypto.c` | — | `test_crypto.c` |

The cores take time as a parameter and storage, randomness and outputs as injected function
pointers, so tests drive them deterministically: a simulated reboot is a fresh core restored
from the fake store; timeouts are just timestamps. `cb_log.h` maps `ESP_LOGx` to ESP-IDF on
the device and to nothing on the host.

How the tests are built ([`firmware/host_test/CMakeLists.txt`](../firmware/host_test/CMakeLists.txt)):

- mbedTLS **3.6.4**, the version ESP-IDF 5.5.1 ships, and Unity 2.6.1 are downloaded with
  pinned SHA-256 checksums;
- the modules compile with `-Wall -Wextra -Werror`, and with **AddressSanitizer and UBSan**
  (`-DCB_SANITIZE=OFF` to disable), so out-of-bounds reads and writes crash the test even
  when the assertions wouldn't notice;
- test values come from `tools/test_vectors.json` (`test_support.c`), the same file as the
  app's tests and the firmware self-test.

The suites were checked by mutation: deliberately breaking the replay check, the counter
update, authentication handling, the pairing-window check, the chunk bounds check, the TEXT
length check, the typing limit or the NUL-in-type check each makes a suite fail.

### End-to-end checklist

1. Fresh pairing works; the codes on the phone and the computer match.
2. Short text with and without the agent (typed vs. clipboard).
3. Text over 8 KB without the agent → "too long to type"; with the agent → clipboard.
4. An image with the agent → clipboard; without → "needs the agent".
5. Kill the agent mid-session → app switches to "types on computer" within ~5 s.
6. Trackpad: move, tap, two-finger tap, scroll, drag with Left held, then disconnect mid-drag
   (button must release).
7. Typing: letters, Backspace, Return, a ⌘ shortcut.
8. Reboot the dongle (unplug/replug) → app reconnects and sends without re-pairing.
9. Pair the same phone again → sends still work (new key, counter back at 0).

## Shared test vectors

The crypto exists three times: Python reference, C firmware, Dart app. They're kept honest by
one set of vectors:

```
tools/gen_test_vectors.py  ──writes──▶  tools/test_vectors.json
                                          │
                 app/test/crypto_test.dart reads it directly
                 firmware/main/cb_crypto.c  cbc_selftest() has the same values as hex literals
```

To change anything in the crypto or message format:

```bash
python3 -m venv /tmp/cbvenv && /tmp/cbvenv/bin/pip install cryptography
# edit tools/gen_test_vectors.py
/tmp/cbvenv/bin/python tools/gen_test_vectors.py > tools/test_vectors.json
```

Then:

1. update the hex literals and expectations in `cbc_selftest()` (`firmware/main/cb_crypto.c`);
2. run `flutter test test/crypto_test.dart`;
3. flash and confirm `crypto self-test passed` on the console.

The keys in the vectors are the RFC 7748 §6.1 test keys, so the X25519 part is checked against
a published standard as well as against Python.

## Debugging

### Dongle log

```bash
cd firmware && ./flash.sh monitor
```

Opening the port prints a status summary (boot messages are gone by the time a terminal can
attach): crypto self-test, USB, agent, pairing state and app fingerprint, counter, free PSRAM.
Useful tags: `ble`, `pairing`, `transfer`, `agent`, `usb`, `main`.

Only one program should read the port at a time. If the agent is running, either stop it or
use `clipbridge-agent --verbose`, which prints the dongle's log lines prefixed with `dongle|`.

### App

- **Dongle list → Recent activity → full log** shows connection events, pairing steps, ping replies and every send
  with size, time and throughput.
- The **ping** button (on the full log) writes Transfer Control `0x05`; the reply proves the
  notification path works.
- For raw GATT access independent of the app, use **nRF Connect** on the phone. Writes to
  Clipboard Write fail with `0x80` unless you're paired — expected.

### Agent link by hand

```bash
. ~/esp/esp-idf/export.sh
python - <<'EOF'
import serial, time
from serial.tools import list_ports
port = next(p.device for p in list_ports.comports() if p.vid == 0x303a and p.pid == 0x4005)
s = serial.Serial(port, 115200, timeout=0.3)
s.write(b"#CB1 HELLO test/0\n"); time.sleep(0.5)
print(s.read(4096).decode(errors="replace"))   # expect "#CB1 READY <version>"
EOF
```

### USB

- `ioreg -p IOUSB -w0 | grep ClipBridge` — `!registered, !matched` means macOS is waiting for
  you to allow the accessory.
- `system_profiler SPUSBDataType | grep -A6 ClipBridge` — PID `0x4005` is the app firmware,
  `0x1001` is the ROM bootloader.

## Extending ClipBridge

### A new content type (e.g. `text/rtf`)

1. **App**: send it with `DongleController.sendPayload('text/rtf', bytes)`.
2. **Firmware**: nothing, if it should go to the agent — `route()` forwards any type to the
   agent when present. If it can be typed without the agent, add it to `route()` in `main.c`.
3. **Agent**: add a match arm in `set_clipboard()` in `agent/src/main.rs`.
4. **Docs**: list it in protocol.md under the agent `CLIP` line.

Content types live inside the encryption and are at most 63 bytes.

### A new input op

1. Pick the next op byte; add `CB_OP_…` to `cb_protocol.h`.
2. Parse it in `handle_input()` in `main.c`; add an event type in `usb_keyboard.c` if it
   needs new HID behaviour (only the `hid` task may write HID reports).
3. Add a method to `InputBatch` (`app/lib/remote/input_ops.dart`) and a byte-exact test in
   `app/test/input_ops_test.dart`.
4. Document it in protocol.md.

### A new GATT characteristic

1. Add the UUID (next free short id under base `7a1cXXXX-…`) and definition in
   `ble_clipboard.c`; add a callback to `cb_ble_callbacks_t` rather than calling other modules
   from the BLE layer.
2. Add the UUID to `app/lib/ble/clipbridge_uuids.dart` and look it up in
   `ClipBridgeDevice.connect`.
3. iOS caches GATT tables per device. If the app can't find a new characteristic, toggle the
   phone's Bluetooth off and on.

### Changing the message format

Bump the version byte (currently `0x02`) in `cb_crypto.c`, `clipbridge_crypto.dart` and the
vector generator; regenerate vectors; update all three. Old app builds will then fail with
`0x83`, so update the dongle and the app together.

### Breaking changes and the version handshake

Any change an older app or dongle can't handle bumps the protocol: `CB_PROTOCOL_VERSION` in
`cb_protocol.h` and `DongleVersion.appProtocol` in `app/lib/ble/dongle_version.dart`, plus a
row in protocol.md's [Versions](protocol.md#versions) table. When one side drops support for
older peers, raise its minimum too (`CB_MIN_APP_PROTOCOL` on the dongle,
`DongleVersion.minDongleProtocol` in the app). The app reads Version before pairing and shows
"Update the dongle firmware" or "Update the app" instead of a pairing error.

### USB descriptor changes

Adding interfaces, endpoints or HID reports changes what macOS sees: expect the *Allow
accessory* prompt again. The ESP32-S3 has a limited number of IN endpoints; HID uses one and
CDC two. Prefer HID report IDs over new interfaces.

## Build quirks

| Quirk | Handling |
|---|---|
| ESP-IDF fails on paths with spaces (`ldgen`, `x509_crt_bundle.S`) | builds go to `~/esp/builds/clipbridge` via `idf.py -B`; the cert bundle is disabled in `sdkconfig.defaults` |
| `sdkconfig` overrides `sdkconfig.defaults` | after changing `sdkconfig.defaults`, delete `firmware/sdkconfig` so it's regenerated |
| Flashing at 460800 baud drops out on the S3's native USB | `flash.sh` uses 115200 |
| esp_tinyusb 3.x has a new API | pinned to `^3.0.0` in `main/idf_component.yml`; most online examples use 1.x |
| flutter_blue_plus 2.x requires a `license:` argument | the app uses `License.nonprofit`; commercial use needs a paid FlutterBluePlus licence |
| `flutter run` hangs installing to a newer iOS than Xcode supports | use `flutter build ios` + `xcrun devicectl device install app` |
