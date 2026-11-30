# Architecture

ClipBridge has three programs that talk over two links:

| Component | Language / stack | Runs on | Talks to |
|---|---|---|---|
| **App** (`app/`) | Flutter 3, Riverpod, flutter_blue_plus, sqflite_sqlcipher, package:cryptography | iPhone | dongle over BLE |
| **Firmware** (`firmware/`) | C, ESP-IDF 5.5, NimBLE, TinyUSB (esp_tinyusb 3), mbedTLS | Seeed XIAO ESP32-S3 | phone over BLE, computer over USB |
| **Agent** (`agent/`) | Rust, serialport, arboard, image | the computer | dongle over USB CDC serial |

The byte-level formats are in [protocol.md](protocol.md); the security reasoning is in
[security.md](security.md). This document explains how the pieces are put together and why.

- [The two links](#the-two-links)
- [Data flows](#data-flows)
- [Firmware](#firmware)
- [App](#app)
- [Agent](#agent)
- [Design decisions](#design-decisions)
- [Limitations and future work](#limitations-and-future-work)

## The two links

**Phone → dongle: Bluetooth LE GATT.** The dongle is a BLE peripheral with two services:
a *Clipboard service* (where encrypted content and remote-control input are written) and a
*Crypto service* (pairing and the replay counter). Everything written to the clipboard
service is encrypted and authenticated with a key that only the paired phone and the dongle
know. The phone is always the one that starts the connection.

**Dongle → computer: USB.** The dongle is a USB composite device:

| Interface | Class | Used for |
|---|---|---|
| 0 | HID, report ID 1 | keyboard: typing text, key taps, shortcuts |
| 0 | HID, report ID 2 | mouse: trackpad movement, clicks, scrolling |
| 1–2 | CDC ACM (virtual serial port) | the dongle's log output **and** the agent protocol |

The keyboard path needs no software on the computer. The serial port is what the optional
agent uses to receive clipboard content (text, HTML, images) and set it on the system
clipboard directly.

## Data flows

### Sending short text

Messages that fit in 512 bytes go in a single BLE write. The write is acknowledged, so if
the dongle rejects it (not paired, no USB host, …) the app gets the reason immediately as
an ATT error code.

```mermaid
sequenceDiagram
    participant U as User
    participant A as App
    participant D as Dongle
    participant G as Agent
    participant C as Computer
    U->>A: Send clipboard
    A->>A: save to history (SQLite)
    A->>A: payload = [mime][data]<br/>AES-GCM encrypt with counter n
    A->>D: write Clipboard Write (with response)
    D->>D: check counter > last, decrypt, verify tag
    alt agent running
        D->>G: #CB1 CLIP id text/plain base64
        G->>C: set clipboard
        G->>D: #CB1 ACK id
    else no agent
        D->>C: USB HID keystrokes
    end
    D-->>A: write OK (or ATT error 0x80–0x8B)
    A->>U: "Copied to your computer's clipboard" / "Typed on your computer"
```

### Sending an image (chunked transfer)

Anything over 512 bytes is encrypted **once** as a single message and the ciphertext is split
into chunks. Chunks use write-without-response for throughput; the dongle reports progress
and the final result as notifications.

```mermaid
sequenceDiagram
    participant A as App
    participant D as Dongle (NimBLE task)
    participant W as Dongle (transfer worker)
    participant G as Agent
    A->>A: shrink image (≤1920 px, PNG or JPEG)<br/>encrypt whole payload once
    A->>D: Transfer Control: START id, total
    D->>D: allocate buffer in PSRAM
    D-->>A: notify STARTED id, 0
    loop every MTU−10 bytes
        A->>D: Clipboard Write (no response): [0xC0][id][offset][bytes]
        D->>D: copy into buffer
        D-->>A: notify PROGRESS (every 16 KB)
    end
    A->>D: Transfer Control: END id
    D->>W: hand over buffer
    W->>W: decrypt in place, verify GCM tag
    W->>G: #CB1 CLIP id image/jpeg base64… (streamed)
    G->>G: decode, set clipboard image
    W-->>A: notify RESULT id, 0
```

### Pairing

The dongle has no screen, so it "displays" the pairing code by typing it on the computer.
Both sides commit to a random nonce before seeing the other's, which is what makes the
6-digit code meaningful (see [security.md](security.md#pairing)).

```mermaid
sequenceDiagram
    participant U as User
    participant A as App
    participant D as Dongle
    participant C as Computer
    Note over D: unpaired: window open by itself<br/>paired: user holds BOOT 2 s
    D-->>A: Pairing Status: window open
    U->>A: Pair (pick Mac / Windows once)
    A->>D: KX write [0x01][app_pub]
    D->>D: pick Nd, Cd = SHA-256(… ‖ Nd)
    A->>D: KX read → [0x01][dev_pub][Cd]
    A->>D: KX write [0x02][Na][host]
    D->>C: agent window, else opens Spotlight / Start and types the code
    A->>D: KX read → [0x02][Nd]
    A->>A: check Cd, compute code
    A->>U: shows 123 456
    U->>U: compare codes
    U->>D: short-press BOOT (LED solid → off)
    D->>D: store app_pub, Nd, Na; derive session key
    D-->>A: Pairing Status: paired, fingerprint(app_pub), pairing id
    A->>A: store dev_pub, Nd, Na in Keychain, derive session key
```

### Remote control

The trackpad and keyboard send `x-cb/input` messages: small encrypted batches of
KEY / CHAR / MOUSE / TEXT ops. The app accumulates finger movement and flushes it at most
every 16 ms, but only once the previous batch has gone out, so a slow link drops resolution
rather than building up lag. These go to USB HID even when the agent is running.

## Firmware

### Modules

| File | Responsibility |
|---|---|
| `main.c` | Startup and wiring; decrypt → router; Device Status; status summary on the log port |
| `router.c/.h` | Payload parsing, routing rules, input ops (hardware-free, unit-tested) |
| `ble_clipboard.c/.h` | NimBLE GATT services, advertising, notifications, fast-link request (DLE, 2M PHY, 15–30 ms interval) |
| `pairing_core.c/.h` | Pairing state machine, BOOT timing, session key, replay counter (hardware-free, unit-tested) |
| `pairing.c/.h` | Lock, NVS storage, BOOT button, LED and polling task around the core |
| `cb_crypto.c/.h` | Stateless crypto: X25519, commitment, pairing code, HKDF, AES-GCM decrypt, boot self-test |
| `transfer_core.c/.h` | Chunked-transfer state machine and reassembly (hardware-free, unit-tested) |
| `transfer.c/.h` | PSRAM allocation and the worker task for decrypt and delivery |
| `ota_core.c/.h` | Firmware update: signature and security-version checks, in-order writes, resume, image hash (hardware-free, unit-tested) |
| `ota.c/.h` | `esp_ota_*` partition writes, stored security version, reboot, keep-or-roll-back self-check at boot |
| `ota_key.c` | The release public key updates must be signed with (made by `tools/ota_sign.py`) |
| `usb_keyboard.c/.h` | TinyUSB composite device, HID task (keyboard + mouse + consumer control), CDC receive, 1200-baud bootloader entry |
| `hid_order.c/.h` | Keeps key presses in order with text still being typed (hardware-free, unit-tested) |
| `agent_link.c/.h` | `#CB1` line protocol over CDC, agent presence, streaming CLIP output |
| `cb_protocol.h` | Wire constants shared across modules: error codes, opcodes, content types |

### Tasks

| Task | Core | Priority | Does |
|---|---|---|---|
| NimBLE host | 0 | (NimBLE default) | GATT callbacks: pairing writes, short messages (decrypt + route inline), chunk copies |
| `transfer` worker | 0 | 4 | decrypt + route a completed chunked transfer (can take seconds for MBs) |
| `pair_btn` | 0 | 3 | polls BOOT every 20 ms, drives the LED, pairing timeouts |
| `ota` | 0 | 4 | firmware update ops: signature check (needs more stack than the NimBLE task has), flash writes |
| TinyUSB device | 1 | 5 | USB stack; CDC receive callback hands bytes to `agent_link` |
| `hid` | 1 | 5 | the only writer of HID reports: mouse events first, then keys whose preceding text is typed, then up to 8 typed chars (stopping where the next key was sent), repeat |
| `agent` | 1 | 4 | parses agent lines, tracks presence (5 s timeout) |
| esp_timer | — | — | deferred work that can't run inside the USB task: bootloader reboot, status summary |

This follows the [requirements](requirements.md)' split: radio and crypto on core 0, USB on core 1.

### Memory

- **Internal RAM (~300 KB free)**: everything by default, including NimBLE.
- **PSRAM (8 MB octal)**: only chunked-transfer buffers, allocated explicitly with
  `heap_caps_malloc(MALLOC_CAP_SPIRAM)` (`CONFIG_SPIRAM_USE_CAPS_ALLOC`), up to 4 MB each.
- **NVS** (namespace `cbpair`): `dev_priv` (device X25519 private key), `peer_pub` (paired
  app's public key), `counter` (replay-counter reservation). Namespace `cbota`: `secver`,
  the lowest security version a firmware update may have.
- **Flash** ([`partitions.csv`](../firmware/partitions.csv)): NVS, OTA data, and two 3 MB
  app slots (`ota_0`, `ota_1`). An update goes to the slot that isn't running.

### Routing rules

After decryption, `route()` in `main.c` decides where content goes:

1. No USB host attached → error `0x84`.
2. `x-cb/input` → HID, always.
3. Agent present → agent (any content type).
4. `text/plain` up to 8 KB → typed via HID.
5. Anything else → error `0x88` (needs agent) or `0x89` (too long to type).

## App

### Layers

```
home/  workspace/          UI: home screen of apps and widgets; each app is a page of blocks
screens/  widgets/         Dongles, pairing, firmware update, Library editor
store/ scripts/ ai/ share/ extensions, sandboxed scripts, Chat, .clipbridge files
        │
state/                     Riverpod: DongleController (connection, pairing, sending, progress)
        │                            HistoryController, LibraryController, LayoutController
        │
ble/  pairing/  remote/    ClipBridgeDevice (GATT wrapper, ordered send queue, chunking)
crypto/  history/  media/  PairingSession, InputBatch/RemoteInput, ClipBridgeCrypto, KeyStore,
                           HistoryRepository (SQLite + FTS5), image_prep
```

### Key classes

| Class | File | Notes |
|---|---|---|
| `DongleController` | `state/dongle_controller.dart` | Scans for the service UUID (preferring the last-used dongle), connects, reconnects every 3 s after a drop, restores the pairing, exposes `DongleState` |
| `AppRoot` | `screens/app_root.dart` | Shows the welcome on first run, then the home screen; pairing opens from the header's dongle button |
| `HomeScreen` | `home/home_screen.dart` | Pages of tiles on a 4×6 grid (`home/home_model.dart`); wiggle mode to drag, resize and remove; a hold menu per tile. Edits are pure functions in `home/home_edits.dart` |
| `BlockPage` | `workspace/block_page.dart` | Draws an app's page from its sections and blocks; the layout format is in `workspace/model.dart` ([design notes](design/modular-frontend.md)) |
| `LayoutController` | `state/layout_controller.dart` | The user's home screens (JSON in the `layouts` table) and which dongle uses which; seeds the standard home on first run; `activeLayoutProvider` picks the targeted dongle's layout or the default, and the app theme follows it |
| `ModuleRegistry` | `workspace/module_registry.dart` | Every kind of block: where it can go, its sizes and settings, and the widget that draws it (`workspace/modules/`) |
| `HistoryController` | `state/history_controller.dart` | Saves text *before* sending so failed sends can be retried; refreshes on every change |
| `ClipBridgeDevice` | `ble/clipbridge_device.dart` | One instance per connection; all sends go through a single queue so counters reach the dongle in order; handles replay resync and chunked transfers |
| `PairingSession` | `pairing/pairing_session.dart` | App side of commit/reveal; aborts if the dongle's reveal doesn't match its commitment |
| `KeyStore` | `crypto/key_store.dart` | App key pair and paired dongles in the Keychain (`flutter_secure_storage`) |
| `ClipBridgeCrypto` | `crypto/clipbridge_crypto.dart` | Mirrors `cb_crypto.c`; checked against `tools/test_vectors.json` |
| `HistoryRepository` | `history/history_repository.dart` | `clips` table + external-content FTS5 index kept in sync by triggers |
| `MacroRunner` | `library/macro_runner.dart` | Plays library macros: groups keys and text into input batches, pausing at each wait |
| `DuckyScript` | `library/ducky_script.dart` | Parses a DuckyScript subset into macro steps (all or nothing, errors name the line) and exports them back; runs only on the phone |
| `RemoteInput` | `remote/remote_input.dart` | Motion accumulation, 16 ms frames, no backlog |
| `prepareImage` | `media/image_prep.dart` | Platform decoder for resizing; JPEG encoding on a background isolate |
| `ScriptEngine` | `scripts/script_engine.dart` | Runs an extension's JavaScript in a sandbox with only the narrow `cb` API ([extensions.md](extensions.md#scripts)) |
| `ChatController` | `ai/chat_controller.dart` | Streams replies from Claude or OpenRouter with the user's own key; every read of the user's data is approved on the phone |

The app is foreground-only by design ([requirements](requirements.md)): it connects when opened and the
user actively sends.

## Agent

A single-threaded loop (`agent/src/main.rs`), plus a thread per command job when commands
are turned on (`agent/src/shell.rs`, [app-commands.md](app-commands.md)):

1. Find the serial port with USB VID `0x303a`, PID `0x4005` (prefers `/dev/cu.*` on macOS).
2. Open it **without** an exclusive lock, so `firmware/flash.sh` can still reach the dongle.
3. Send `#CB1 HELLO` immediately and every 2 s; read lines with a 200 ms timeout.
4. On `CLIP`: decode base64, set text / HTML / image on the clipboard with `arboard`, reply `ACK` or `NAK`.
5. On any error (unplugged, reflashed), wait 1 s and start over.

`clipbridge-agent install` starts the agent now and at every login, without admin rights: a
launchd LaunchAgent on macOS (`~/Library/LaunchAgents/com.clipbridge.agent.plist`, with
`KeepAlive`), the per-user Run key on Windows, and an XDG autostart entry on Linux.

## Design decisions

| Decision | Why |
|---|---|
| **ESP-IDF, not Arduino** | Full control of NimBLE, TinyUSB composite descriptors, PSRAM and NVS. |
| **App-level encryption, not BLE bonding** | BLE pairing on a display-less peripheral can only do "Just Works" (no MITM protection). App-level X25519 with a code typed on the computer gives real MITM protection and keeps the agent out of the trust boundary for key material. |
| **Commit/reveal pairing code** | A plain hash of two public keys lets an attacker grind ~10⁶ keys until codes collide. Committing to nonces first leaves a 1-in-10⁶ guess. |
| **Typing the pairing code** | The dongle has no display; the computer it's plugged into is the natural screen. |
| **BOOT button confirms pairing** | Physical presence: nobody can pair a dongle they can't touch. |
| **One CDC port for logs and agent** | A second CDC interface would exceed the ESP32-S3's USB IN-endpoint budget (HID + CDC already use three). Agent lines are tagged `#CB1 ` and everything else is ignored. |
| **Keyboard and mouse share one HID interface** | Same endpoint budget; report IDs 1 and 2 separate them. Costs BIOS boot-protocol support, which a dongle for a running OS doesn't need. |
| **Encrypt once, then chunk** | One GCM tag authenticates the whole transfer; per-chunk crypto would add 25 bytes and a decrypt per chunk for no security gain. |
| **No per-chunk ACKs** | The BLE link layer already retransmits and keeps order. The dongle detects gaps by offset and the app resends the whole transfer on failure. |
| **Replay counter reserved in blocks of 1000** | Persisting every counter value would mean a flash write per mouse movement at 60 Hz. |
| **Dongle decrypts, agent gets plaintext** | Setting the clipboard needs plaintext. The USB cable gets the same trust as the keyboard path. See [security.md](security.md#the-desktop-agent). |
| **Rust for the agent** | Single binary with no runtime to install; `arboard` and `serialport` work on macOS, Windows and Linux. |
| **package:cryptography, not pointycastle** | pointycastle has no X25519. |
| **Riverpod** | Less boilerplate than Bloc for a first Flutter project; the [requirements](requirements.md) asked for one or the other, used consistently. |
| **sqflite_sqlcipher + FTS5, not drift** | No code generation, same API as sqflite, and SQLCipher's iOS build includes FTS5. The database key is a random raw key, so there's no slow passphrase derivation on each open. |
| **Builds outside the project folder** | ESP-IDF breaks on the space in "ESP Clipboard"; `flash.sh` builds in `~/esp/builds/clipbridge`. |

## Limitations and future work

| Limitation | Notes |
|---|---|
| **Image transfers are slow (~16 KB/s)** | A 537 KB JPEG took ~35 s. The fast-link request (DLE, 2M PHY, 15 ms interval) doesn't appear to take effect; measure the negotiated parameters before tuning. |
| **US keyboard layout only** | Typing and CHAR ops use the US HID table; non-ASCII becomes `?`. With the agent, text goes via the clipboard and any Unicode works. |
| **One paired phone per dongle** | Pairing a new phone replaces the old one. |
| **One dongle connected at a time** | A phone can pair with several dongles and switch between them, but stays connected to one. Dongles that aren't connected show when they were last seen, not whether they're in range. |
| **Images aren't saved to history** | History stores text only. |
| **iOS only tested** | Android permissions are declared but the app hasn't been run on Android. |
| **No NVS encryption or secure boot** | Someone with the dongle in hand can read its keys over USB. See [security.md](security.md#physical-access-to-the-dongle). |
| **First update needs USB** | A dongle flashed before signed updates existed needs one USB flash with `flash.sh`; after that, updates come over Bluetooth. |
| **Foreground only** | By design; the app connects when opened. |
| **Home screens stay on the phone** | No sync; move them between phones as `.clipbridge` files from the Share app. |
| **Blocks inside an app don't drag** | Home screen tiles drag and resize; the blocks on an app's page move with move up / move down in edit mode. |
| **Agent tested on macOS** | It builds for Windows and Linux (release binaries for both) and starts at login there, but has had little testing on them; there are no installers. |

Open questions from the [requirements](requirements.md) that remain open: Windows and
Linux agent packaging, NVS encryption + secure boot, and a custom PCB for a smaller dongle.
