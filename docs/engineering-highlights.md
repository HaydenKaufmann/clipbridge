# Engineering highlights

The problems in ClipBridge that took the most thought, what I chose, and what it cost.
The full decision table is in [architecture.md](architecture.md#design-decisions); the
security reasoning is in [security.md](security.md).

## Pairing a device that has no screen

The dongle has no display and one button, but pairing still has to resist a
man-in-the-middle attack.

- **Why not just use BLE bonding:** a display-less BLE peripheral can only do "Just Works",
  which has no MITM protection.
- **What I did:** X25519 key agreement at the app layer, confirmed by a 6-digit code. The
  dongle *types* the code into the computer it's plugged into, so the computer is the
  screen, and a press of the BOOT button proves someone is physically there.
- **The subtle part:** a code that's just a hash of the two public keys can be beaten. An
  attacker grinds about 10⁶ keys until the codes collide. So each side first commits to a
  random nonce and reveals it only after the keys are exchanged. That leaves an attacker a
  single 1-in-10⁶ guess. The session key is derived with HKDF from both keys and both
  nonces, so every pairing gets a new key.

## Replay protection without wearing out flash

Every message, including each 60 Hz trackpad movement, carries a 64-bit counter. The dongle
rejects any counter it has already seen, even across reboots.

- **The obvious way:** saving every counter value would mean a flash write per mouse
  movement.
- **What I did:** the dongle saves a *reservation* 1000 ahead. After a reboot, everything
  below the reservation counts as used, so there's one flash write per 1000 messages.
  The counter only moves forward after a message authenticates, so forged headers can't
  burn through it.

## Fitting into the ESP32-S3's USB endpoint budget

The dongle is a keyboard, a mouse and a serial port at once. The chip has few IN endpoints.

- Keyboard and mouse share one HID interface, told apart by report IDs. This gives up BIOS
  boot-protocol support, which a dongle for a running OS doesn't need.
- Logs and the desktop agent share one CDC serial port. Agent lines are tagged `#CB1 `
  and everything else is ignored, because a second CDC interface wouldn't fit.

## Large transfers over Bluetooth LE

Images and long text (up to ~4 MB) arrive in chunks and are reassembled in the dongle's
8 MB PSRAM.

- **Encrypt once, then chunk:** one GCM tag covers the whole transfer. Encrypting each chunk
  would add 25 bytes and a decrypt per chunk without improving security. A tampered chunk
  makes the whole transfer fail at the end: a denial of service, not a forgery.
- **No per-chunk ACKs:** the BLE link layer already retransmits and keeps order. The dongle
  detects gaps by offset, and the app resends on failure.
- **Known limit:** throughput is about 16 KB/s (a 537 KB JPEG took ~35 s). The fast-link
  request doesn't appear to take effect, and measuring the negotiated parameters is the
  next step. This is in [the limitations](architecture.md#limitations-and-future-work).

## Updating the firmware of a USB keyboard safely

A firmware update arrives over the encrypted session, but a compromised phone shouldn't be
able to reflash something that can type on your computer.

- The dongle checks an ECDSA P-256 signature over a manifest holding the image's SHA-256,
  length and security version, *before* writing anything to flash.
- A security version stored on the dongle blocks downgrades to old signed releases with
  known holes.
- A first-boot self-check with rollback stops a signed image that doesn't start from
  bricking the dongle.
- The extension catalogue is signed too (Ed25519), so the app knows the list is genuine.

## Two crypto stacks, one answer

The dongle (mbedTLS, C) and the app (package:cryptography, Dart) must agree byte for byte.

- An independent Python reference ([`tools/gen_test_vectors.py`](../tools/gen_test_vectors.py))
  generates shared test vectors.
- The app checks them in unit tests. The dongle checks them in a **self-test at every boot**,
  and refuses to start Bluetooth if it fails, rather than running with broken crypto.

## Testing and CI

- **Firmware:** the protocol, pairing, crypto, OTA and transfer logic is written to build on
  a desktop too, and runs there under AddressSanitizer and UBSan with two compilers.
  clang-format and cppcheck run as well.
- **App:** about 400 widget and unit tests, `flutter analyze --fatal-infos` with strict
  casts, inference and raw types, and `dart format` checks.
- **Agent:** `cargo fmt`, Clippy with warnings as errors, and tests on macOS, Windows and
  Linux.
- **Releases:** tagged releases build firmware and agent binaries, and sign the firmware.
