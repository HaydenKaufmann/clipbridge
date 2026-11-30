# Requirements

The decisions ClipBridge started from, before any code, and what became of each. Where the
build went a different way, the reason is in [architecture.md](architecture.md#design-decisions)
or [security.md](security.md).

## Starting decisions

| Decision | Choice at the start | What was built |
|---|---|---|
| Direction | Phone → computer | Both: the phone can also fetch the computer's clipboard |
| Modes | USB keyboard (plain text, nothing to install) plus an optional agent (images and rich text) | As planned |
| Agent platforms | macOS, Linux, Windows | Tested on macOS; builds for all three |
| Crypto | End to end: X25519 key exchange, AES-256-GCM | As planned, plus a commit/reveal pairing code and HKDF session keys |
| App | Flutter with flutter_blue_plus | As planned; first Flutter project |
| App features | Clipboard history with search and pins | As planned, plus trackpad, Library, home screen, Store and AI chat |
| Hardware | ESP32-S3 as a dongle with no display | Seeed XIAO ESP32-S3 |

## Planned architecture

| Layer | Planned | What was built |
|---|---|---|
| Firmware framework | ESP-IDF, not Arduino | As planned |
| USB | TinyUSB composite: HID keyboard + CDC serial | Plus a mouse, sharing the HID interface (USB endpoint budget) |
| Cores | Core 0: BLE and crypto. Core 1: USB | As planned |
| Firmware crypto | mbedTLS X25519 and AES-256-GCM | As planned |
| App crypto | pointycastle | package:cryptography (pointycastle has no X25519) |
| History storage | sqflite or drift, full-text search | sqflite_sqlcipher with FTS5, encrypted at rest |
| State management | Riverpod or Bloc, used consistently | Riverpod |
| Background mode | Foreground only | As planned |
| Agent | Python or Go/Rust, polling each OS's clipboard | Rust, a single binary using `arboard` and `serialport` |
| Key storage | Dongle NVS; phone secure storage | As planned (Keychain via flutter_secure_storage) |
| Nonces | Incremented per message | A 64-bit counter, replay-checked by the dongle and saved in blocks of 1000 |
| Threat model | The agent sees only ciphertext | Changed: the dongle decrypts and the agent gets plaintext over USB, since setting a clipboard needs it ([why](security.md#the-desktop-agent)) |

## Planned GATT services

| Characteristic | Short UUID | Purpose |
|---|---|---|
| Clipboard Write | `0x0001` | Encrypted clipboard chunks from the app |
| Transfer Control | `0x0002` | Start, end and cancel transfers |
| Device Status | `0x0003` | USB state, mode, errors |
| Key Exchange | `0x0010` | X25519 public keys during pairing |
| Session Nonce | `0x0011` | The current message counter |
| Pairing Status | `0x0012` | Paired or not, key fingerprint |

The built protocol keeps these short IDs and adds more; see [protocol.md](protocol.md#gatt).

## Two modes compared

| | Keyboard mode (nothing installed) | Agent mode |
|---|---|---|
| Setup | Plug in, pair | Plug in, pair, install the agent |
| Plain text | Typed by the USB keyboard | Set on the clipboard |
| Images, rich text | No | Yes |
| Speed | Limited by HID reports (~500 chars/s measured) | Near instant |
| Types into the focused window | Yes | No |
| Works on | Any OS with a USB keyboard | Wherever the agent runs |

## Open questions

| # | Question | Outcome |
|---|---|---|
| 1 | Agent language | Rust |
| 2 | Chunking images over BLE | Encrypt once, then chunk; reassembled in PSRAM; no per-chunk ACKs ([protocol](protocol.md#chunked-transfers)) |
| 3 | Key storage on iOS | Keychain via flutter_secure_storage |
| 4 | NVS encryption and secure boot | Still open ([security](security.md#physical-access-to-the-dongle)) |
| 5 | Rich text over BLE | HTML is sent as its own content type to the agent |
| 6 | Dev board or custom PCB | Dev board; a custom PCB is still a stretch goal |
