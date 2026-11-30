# ClipBridge

[![CI](https://github.com/HaydenKaufmann/clipbridge/actions/workflows/ci.yml/badge.svg)](https://github.com/HaydenKaufmann/clipbridge/actions/workflows/ci.yml)

Send your phone's clipboard to any computer — and use your phone as its trackpad and
keyboard — through a tiny USB dongle, end-to-end encrypted over Bluetooth LE.

```
 iPhone app ──── BLE, X25519 + AES-256-GCM ────▶ ESP32-S3 dongle ──── USB ────▶ computer
 (Flutter)                                        (keyboard, mouse,              (types it, or the
                                                   serial port)                   agent sets the clipboard)
```

Plug the dongle into a computer and it shows up as a USB keyboard and mouse, so it works
with **no software installed**: text you send from your phone is typed out. Install the
small **desktop agent** and the dongle hands content to it instead, so text lands on the
clipboard instantly — and images work too.

<p align="center">
  <img src="docs/images/app-home.png" width="250" alt="The home screen, connected: a trackpad with left and right buttons, Send clipboard, and an Ask AI prompt">
  <img src="docs/images/app-computer-setup.png" width="250" alt="Computer Setup: the agent is running on the computer, with Install, Test, Computer and Uninstall buttons">
  <img src="docs/images/app-dongles.png" width="250" alt="Dongles: connected, plugged in, clipboard mode with the agent, X25519 and AES-256-GCM encryption, firmware version">
</p>

<p align="center">
  <img src="docs/images/setup.gif" width="300" alt="First run at 3× speed: the welcome tour, pairing with a 6-digit code, then Computer Setup installs the agent and tests it">
  &nbsp;&nbsp;
  <img src="docs/images/splash.gif" width="300" alt="The launch animation: a Game of Life soup settles into the CLIP BRIDGE logo">
  <br>
  <sub>First run at 3×: welcome, pairing, installing the agent from the phone · The launch animation is Conway's Game of Life</sub>
</p>

**For reviewers:** the most interesting problems (pairing a device with no screen, replay
protection without wearing out flash, signed firmware updates, two crypto stacks that must
agree byte for byte) are written up in
**[docs/engineering-highlights.md](docs/engineering-highlights.md)**.

## Features

| | Without the agent | With the agent |
|---|---|---|
| Plain text | typed via USB keyboard (~500 chars/s, up to 8 KB) | set on the clipboard instantly |
| Long text | — | up to ~4 MB |
| Images (PNG/JPEG) | — | set on the clipboard |
| Trackpad and live keyboard | ✓ | ✓ (always via USB HID) |
| Works on | any OS with a USB keyboard | macOS (tested); Windows and Linux builds |

- **End-to-end encrypted.** X25519 key exchange with a commit/reveal 6-digit pairing code,
  HKDF-derived session key, AES-256-GCM for every message. Replay-protected across reboots.
  Pairing needs a physical button press on the dongle. See [docs/security.md](docs/security.md).
- **Clipboard history** on the phone, with full-text search, pins, swipe-to-delete and resend.
- **Remote control:** trackpad (tap, two-finger tap, two-finger scroll, hold-to-drag), live
  typing through the iOS keyboard, and ⌘ ⌃ ⌥ ⇧ shortcuts with special keys.
- **Home screen like an iPhone's:** pages of apps and live widgets (trackpad, send/get,
  Library, Ask AI) that you drag, resize and rearrange; search across apps, snippets and
  history; transfer progress in the Dynamic Island.
- **Library** of saved snippets, shortcuts and macros (keys, text and pauses), with Face
  ID-locked categories and [DuckyScript](docs/getting-started.md#duckyscript) import/export.
- **Build your own apps** from blocks on the phone, or get them from a **signed store**
  whose apps can run sandboxed JavaScript. Share apps and home screens as `.clipbridge`
  files, reviewed before import. See [Make it yours](docs/getting-started.md#make-it-yours).
- **Ask AI** (optional, your own key): builds apps and snippets, and reads clipboards and
  history with per-use permission. Apps it makes can run commands on the computer through
  the agent, each one approved on the phone. See [docs/app-commands.md](docs/app-commands.md).
- **Signed firmware updates over Bluetooth** (ECDSA P-256, rollback-protected).
- **Large transfers** are chunked over BLE and reassembled in the dongle's PSRAM; images are
  downscaled on the phone first.

## How it fits together

```mermaid
flowchart LR
    subgraph Phone["iPhone — app/ (Flutter)"]
        UI[Home · Remote · Device screens]
        Hist[(Encrypted history<br/>SQLCipher + FTS5)]
        Crypto[X25519 / AES-GCM<br/>keys in Keychain]
    end
    subgraph Dongle["XIAO ESP32-S3 — firmware/ (ESP-IDF)"]
        BLE[NimBLE GATT<br/>clipboard + crypto services]
        Pair[Pairing, session key,<br/>replay counter in NVS]
        Xfer[Chunk reassembly<br/>in 8 MB PSRAM]
        HID[USB HID<br/>keyboard + mouse]
        CDC[USB CDC serial<br/>logs + agent link]
    end
    subgraph Computer
        OS[OS input]
        Agent["clipbridge-agent — agent/ (Rust)"]
        Clip[(System clipboard)]
    end
    UI --> Crypto -- encrypted BLE --> BLE
    UI --- Hist
    BLE --> Pair
    BLE --> Xfer --> Pair
    Pair -- typing / trackpad --> HID --> OS
    Pair -- clipboard content --> CDC <--> Agent --> Clip
```

More detail in [docs/architecture.md](docs/architecture.md).

## Repository layout

| Path | What's there |
|---|---|
| [`firmware/`](firmware/) | ESP-IDF firmware for the Seeed XIAO ESP32-S3 dongle (C) |
| [`app/`](app/) | Flutter phone app (iOS tested; Android permissions set up) |
| [`agent/`](agent/) | Desktop agent that sets the computer's clipboard (Rust) |
| [`docs/`](docs/) | Architecture, wire protocol, security, setup, development, troubleshooting; [`docs/design/`](docs/design/) holds the plans features were built from |
| [`tools/`](tools/) | Reference crypto implementation and shared test vectors (Python) |

## Quick start

You need a [Seeed XIAO ESP32-S3](https://wiki.seeedstudio.com/xiao_esp32s3_getting_started/)
(with its antenna attached), an iPhone, and a Mac with Xcode, ESP-IDF 5.5, Flutter and Rust.
The full walkthrough, including toolchain installation, is in
**[docs/getting-started.md](docs/getting-started.md)**. Tagged
[releases](https://github.com/HaydenKaufmann/clipbridge/releases) include prebuilt firmware
and agent binaries for macOS, Linux and Windows.

```bash
# 1. Firmware: build and flash the dongle
cd firmware && ./flash.sh

# 2. App: build and install on a connected iPhone (set your signing team in Xcode first)
cd app && flutter build ios --release
xcrun devicectl device install app --device <device-id> build/ios/iphoneos/Runner.app

# 3. Agent (optional): from the app's Computer Setup, or
curl -fsSL https://github.com/HaydenKaufmann/clipbridge/releases/latest/download/install.sh | sh
```

Then pair: open the app and tap **Pair** on the dongle it finds. A new dongle opens its
pairing window by itself (to re-pair, hold **BOOT** for 2 s). Check that the code on your
phone matches the one shown on your computer, then press **BOOT** once to confirm.

## Documentation

| Doc | Read it for |
|---|---|
| [Engineering highlights](docs/engineering-highlights.md) | The hardest problems, what was chosen and what it cost |
| [Getting started](docs/getting-started.md) | Installing toolchains, building, flashing, installing, pairing, first use |
| [Architecture](docs/architecture.md) | Components, data flow, tasks and threads, design decisions |
| [Protocol](docs/protocol.md) | Byte-level reference: GATT, pairing, messages, chunking, input ops, agent lines |
| [Security](docs/security.md) | Threat model, what's protected and what isn't, crypto choices |
| [Development](docs/development.md) | CI, formatters and linters, tests, test vectors, releases, debugging, extending the protocol |
| [Extensions](docs/extensions.md) | The extension format, permissions, the signed Store and the script sandbox |
| [Troubleshooting](docs/troubleshooting.md) | Symptoms and fixes |
| [Requirements](docs/requirements.md) | The original requirements and open questions the project started from |
| [firmware/README.md](firmware/README.md) · [app/README.md](app/README.md) · [agent/README.md](agent/README.md) | Per-component guides and code maps |

## By the numbers

- **Three codebases, one protocol:** about 7,000 lines of C (firmware), 44,000 of Dart (app,
  a quarter of it tests) and 1,500 of Rust (agent), plus a Python reference implementation.
- **Tests:** ~490 Flutter tests (unit, widget and accessibility); 137 firmware unit tests
  run on the host under AddressSanitizer and UBSan; agent tests in Rust; shared crypto test
  vectors that the Python, C and Dart implementations must all match byte for byte, also
  checked by a self-test on the dongle at every boot.
- **CI** on every pull request: clang-format and cppcheck, firmware host tests, the ESP-IDF
  build, `flutter analyze` and tests, `cargo clippy` and tests. Tagged releases build
  firmware and agent binaries for macOS, Linux and Windows.

Known limitations and ideas for what's next are listed in
[docs/architecture.md](docs/architecture.md#limitations-and-future-work).

## License

[MIT](LICENSE)
