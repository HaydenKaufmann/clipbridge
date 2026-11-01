# ClipBridge BLE protocol

All UUIDs use the base `7a1cXXXX-5e2b-4c6d-9f3a-1b2c3d4e5f60`.

## GATT

| Service / characteristic | Short id | Properties | Value |
|---|---|---|---|
| **Clipboard Service** | `0x1000` | | advertised |
| Clipboard Write | `0x0001` | write | encrypted message (below) |
| Transfer Control | `0x0002` | write, notify | Phase 1 placeholder: acks `[0xAC, opcode]` |
| Device Status | `0x0003` | read, notify | `[version=1][usb 0/1][mode 0=typing, 1=agent clipboard][error]` |
| **Crypto Service** | `0x1001` | | |
| Key Exchange | `0x0010` | read, write | pairing messages (below) |
| Session Nonce | `0x0011` | read, notify | last accepted counter, u64 big-endian |
| Pairing Status | `0x0012` | read, notify | `[state][fingerprint 8]` |

Pairing states: `0` unpaired, `1` window open, `2` exchanging, `3` awaiting confirm, `4` paired.
The fingerprint is `SHA-256(paired app public key)[0:8]`, or zeros when unpaired.

### ATT application errors

Writes fail with these codes so the app finds out immediately:

| Code | Meaning |
|---|---|
| `0x80` | not paired |
| `0x81` | authentication failed (wrong key or tampered message) |
| `0x82` | replayed or out-of-order counter |
| `0x83` | malformed message |
| `0x84` | no USB host attached |
| `0x85` | typing queue full |
| `0x86` | pairing window not open |
| `0x87` | pairing message out of sequence |

## Pairing

Keys are X25519. The dongle generates its key pair on first boot and keeps it in NVS.
The app keeps its key pair in the iOS Keychain / Android Keystore.

A plain hash of the two public keys would make a weak pairing code: a man in the middle
can grind through ~10^6 key pairs until both sides' codes collide. So both sides commit to
a random nonce before seeing the other's, which leaves an attacker a 1-in-10^6 guess.

1. User holds the dongle's BOOT button for 2 s. The LED blinks; the window stays open for 60 s.
2. App reads Key Exchange → `[0x00][dev_pub 32]` (not needed yet, but lets the app show the dongle).
3. App writes `[0x01][app_pub 32]`. Dongle picks `Nd` (16 random bytes) and computes
   `Cd = SHA-256("ClipBridge commit v1" ‖ dev_pub ‖ app_pub ‖ Nd)`.
4. App reads Key Exchange → `[0x01][dev_pub 32][Cd 32]`.
5. App picks `Na` (16 random bytes) and writes `[0x02][Na 16]`.
6. App reads Key Exchange → `[0x02][Nd 16]` and checks `Cd`. A mismatch aborts pairing.
7. Both sides compute the code:
   `code = u32be(SHA-256("ClipBridge pair v1" ‖ dev_pub ‖ app_pub ‖ Nd ‖ Na)[0:4]) mod 1 000 000`,
   shown as 6 digits. The dongle types it on the computer; the app shows it.
8. If the codes match, the user taps **Codes match** in the app and short-presses BOOT on
   the dongle. Both sides store the peer key only after their own confirmation.

## Session key

```
shared = X25519(own_priv, peer_pub)
key    = HKDF-SHA256(ikm = shared, salt = "ClipBridge session v1",
                     info = dev_pub ‖ app_pub, length = 32)
```

## Encrypted message (Clipboard Write)

```
header = [0x01][counter u64 BE]                 9 bytes, also the AAD
nonce  = [00 00 00 01][counter u64 BE]           12 bytes (prefix 1 = app → dongle)
body   = AES-256-GCM(key, nonce, plaintext, aad = header)
msg    = header ‖ ciphertext ‖ tag(16)
```

The dongle only accepts a counter greater than the last one it accepted, and persists that
value. The app reads Session Nonce after connecting and continues from there, so it never
has to store a counter. The max write is 512 bytes, so plaintext is limited to 487 bytes
until the Phase 7 chunking protocol.

Test vectors: `tools/gen_test_vectors.py`.

## Desktop agent (USB CDC)

The dongle's CDC serial port carries both its log output and the agent protocol.
Agent lines start with `#CB1 ` and end with `\n`; the agent ignores every other line.
(A second CDC port would exceed the ESP32-S3's USB endpoint budget.)

| Direction | Line | Meaning |
|---|---|---|
| agent → dongle | `#CB1 HELLO <agent>/<version>` | sent every 2 s while the agent runs |
| dongle → agent | `#CB1 READY <firmware version>` | reply to each HELLO |
| dongle → agent | `#CB1 CLIP <id> <mime> <base64>` | set the clipboard (`text/plain` for now) |
| agent → dongle | `#CB1 ACK <id>` / `#CB1 NAK <id> <reason>` | result |

The agent counts as present for 5 s after its last HELLO. While it's present, decrypted
text goes to the agent instead of being typed, and Device Status reports mode `1`.

The dongle decrypts before handing text to the agent: setting the clipboard needs the
plaintext, and the USB cable is trusted the same way as the keyboard path. A compromised
agent can read what you send, but it can't forge messages to the dongle or learn the session key.
