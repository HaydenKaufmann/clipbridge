# ClipBridge BLE protocol

Byte-level reference for everything on the wire: phone ↔ dongle over BLE, and dongle ↔ agent
over USB serial. For the why, see [architecture.md](architecture.md) and
[security.md](security.md).

- [GATT](#gatt) · [Versions](#versions) · [ATT application errors](#att-application-errors)
- [Pairing](#pairing) · [Session key](#session-key)
- [Encrypted message](#encrypted-message) · [Chunked transfers](#chunked-transfers)
- [Remote control](#remote-control-trackpad-and-keyboard) · [Dongle name](#dongle-name) · [Computer → phone](#computer--phone) · [Firmware update](#firmware-update) · [Routing](#routing)
- [Desktop agent](#desktop-agent-usb-cdc)

All UUIDs use the base `7a1cXXXX-5e2b-4c6d-9f3a-1b2c3d4e5f60`.

## GATT

| Service / characteristic | Short id | Properties | Value |
|---|---|---|---|
| **Clipboard Service** | `0x1000` | | advertised |
| Clipboard Write | `0x0001` | write, write-no-rsp | encrypted message, or a transfer chunk |
| Transfer Control | `0x0002` | write, notify | chunked transfers (below); `[0x05]` ping → `[0xAC 0x05]` |
| Device Status | `0x0003` | read, notify | `[version=1][usb 0/1][mode 0=typing, 1=agent clipboard][error]` |
| Clipboard Read | `0x0004` | notify | the computer's clipboard, on request ([below](#computer--phone)) |
| Version | `0x0005` | read | `[protocol][min app protocol][fw len][fw version…]` ([below](#versions)) |
| **Crypto Service** | `0x1001` | | |
| Key Exchange | `0x0010` | read, write | pairing messages (below) |
| Session Nonce | `0x0011` | read, notify | last accepted counter, u64 big-endian |
| Pairing Status | `0x0012` | read, notify | `[state][fingerprint 8][pairing id 8]` |

Pairing states: `0` unpaired, `1` window open, `2` exchanging, `3` awaiting confirm, `4` paired.
The fingerprint is `SHA-256(paired app public key)[0:8]` and the pairing id is
`SHA-256("ClipBridge pairing id v1" ‖ Nd ‖ Na)[0:8]` (see [Session key](#session-key)), both
zeros when unpaired. While a new pairing is in progress both still describe the old one. The
pairing id changes every time, even when the same phone pairs again, so the app waits for
*its* id after the BOOT press instead of mistaking the old pairing for the new one.

### Versions

The app reads Version right after connecting, before it checks or starts a pairing. It
needs no pairing, so a mismatch shows up before anything else can fail.

| Byte | Field | |
|---|---|---|
| 0 | protocol | what this firmware speaks |
| 1 | min app protocol | the oldest app protocol it still understands |
| 2 | fw len | length of the next field, 0–31 |
| 3… | fw version | UTF-8, from `esp_app_get_description()` (`git describe`, e.g. `v0.3.0-2-gabc1234`); cut at 31 bytes without splitting a character |

Fields are only ever appended, so readers ignore bytes past the ones they know. Firmware
without this characteristic counts as protocol 1.

| Protocol | Change |
|---|---|
| 1 | session key from the two public keys only |
| 2 | per-pairing session keys (`ClipBridge session v2`, [below](#session-key)) |
| 3 | firmware updates over BLE (`x-cb/ota`, [below](#firmware-update)); the app offers *update firmware* only from 3 on |
| 4 | easier pairing: an unpaired dongle keeps its window open by itself; optional host byte on the nonce write; the same app key may restart an exchange waiting for BOOT |
| 5 | media keys (the CONSUMER input op, [below](#remote-control-trackpad-and-keyboard)); the app sends them only from 5 on (`canSendMediaKeys`) |

The app has its own protocol number and the oldest dongle protocol it supports, and
decides:

- dongle protocol < the app's minimum → **Update the dongle firmware**
- app protocol < the dongle's min app protocol → **Update the app**
- otherwise carry on and check the pairing.

Bump the protocol for any change an older peer can't handle, and the minimum on either
side when it drops support for older peers.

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
| `0x88` | content type needs the desktop agent (e.g. an image while typing) |
| `0x89` | text too long to type (over 8 KB); needs the agent |
| `0x8A` | too large (over 4 MB) or out of memory |
| `0x8B` | transfer failed: missing chunks or unknown transfer |
| `0x8C` | the computer's clipboard is empty, or holds nothing the phone can take |
| `0x8D` | firmware update: not signed with the release key, or the image doesn't match its hash |
| `0x8E` | firmware update: security version below the dongle's (a downgrade) |
| `0x8F` | firmware update: nothing in progress, or a block at the wrong offset |
| `0x90` | firmware update: writing to flash failed |

## Pairing

Keys are X25519. The dongle generates its key pair on first boot and keeps it in NVS.
The app keeps its key pair in the iOS Keychain / Android Keystore.

A plain hash of the two public keys would make a weak pairing code: a man in the middle
can grind through ~10^6 key pairs until both sides' codes collide. So both sides commit to
a random nonce before seeing the other's, which leaves an attacker a 1-in-10^6 guess.

1. A dongle with no pairing keeps its window open by itself, with no deadline (protocol 4).
   To pair again, the user holds BOOT for 2 s; that window stays open for 60 s. The LED
   blinks slowly while a window is open. The app waits for Pairing Status to say the window
   is open before it starts, so the order of BOOT and **Pair** doesn't matter.
2. App reads Key Exchange → `[0x00][dev_pub 32]` (not needed yet, but lets the app show the dongle).
3. App writes `[0x01][app_pub 32]`. Dongle picks `Nd` (16 random bytes) and computes
   `Cd = SHA-256("ClipBridge commit v1" ‖ dev_pub ‖ app_pub ‖ Nd)`.
4. App reads Key Exchange → `[0x01][dev_pub 32][Cd 32]`.
5. App picks `Na` (16 random bytes) and writes `[0x02][Na 16]`, plus on protocol 4 an
   optional host byte saying where to show the code: 0 unknown, 1 macOS, 2 Windows, 3 Linux.
   It isn't authenticated; it only picks where the code is typed.
6. App reads Key Exchange → `[0x02][Nd 16]` and checks `Cd`. A mismatch aborts pairing.
7. Both sides compute the code:
   `code = u32be(SHA-256("ClipBridge pair v1" ‖ dev_pub ‖ app_pub ‖ Nd ‖ Na)[0:4]) mod 1 000 000`,
   shown as 6 digits. The app shows it. On the computer: a desktop agent that sent the
   `paircode` capability shows it in a window (`#CB1 PAIRCODE`); otherwise the dongle opens
   the search box for the host byte (Cmd+Space, or a lone Windows/Super key tap) and types
   `ClipBridge pairing code 123456` there, or types it where the cursor is for host 0.
8. If the codes match, the user short-presses BOOT on the dongle. That press is the
   confirmation: there is nothing to tap in the app. The dongle stores the peer key and both
   nonces; the app stores them once Pairing Status shows this pairing's id.

While the code is shown, a new `[0x01][app_pub]` write is refused unless it carries the
same app key (the phone retrying after a dropped link). A different key could otherwise
swap in its own exchange just before the user presses BOOT.

## Session key

```
shared = X25519(own_priv, peer_pub)
key    = HKDF-SHA256(ikm = shared, salt = "ClipBridge session v2",
                     info = dev_pub ‖ app_pub ‖ Nd ‖ Na, length = 32)
```

`Nd` and `Na` are the nonces from this pairing, so every pairing gets a new key, even
between the same phone and dongle. That's what makes it safe for the message counter to
start again at 0 after pairing: a (key, nonce) pair is never used twice. (Version 1 used
`info = dev_pub ‖ app_pub` only, so re-pairing the same phone reused the old key from
counter 0 again, repeating AES-GCM nonces.)

Each side keeps `peer_pub ‖ Nd ‖ Na` and re-derives the key after a reboot or reconnect.
Pairings stored before version 2 hold only the peer key; both sides ignore them and the user
pairs again.

## Encrypted message

```
payload = [mime length][mime][data]              plaintext, e.g. 0x0a "text/plain" "hello"
header = [0x02][counter u64 BE]                 9 bytes, also the AAD
nonce  = [00 00 00 01][counter u64 BE]           12 bytes (prefix 1 = app → dongle)
body   = AES-256-GCM(key, nonce, payload, aad = header)
msg    = header ‖ ciphertext ‖ tag(16)
```

The dongle only accepts a counter greater than the last one it accepted. It persists a
*reservation* rather than every value: when an accepted counter passes the stored
reservation, the reservation jumps 1000 ahead and is written to flash. After a reboot the
whole reserved block counts as used. This keeps 60 Hz trackpad input from wearing out the
flash while still rejecting replays across reboots. The app reads Session Nonce after connecting and continues from there, so it never
has to store a counter.

A message of up to 512 bytes goes in one write-with-response to Clipboard Write, so errors
come back as the write's ATT error. Anything bigger goes as a chunked transfer.

## Chunked transfers

The whole message is encrypted once, then the ciphertext is split. The GCM tag at the end
authenticates every chunk together, so a tampered or misplaced chunk fails the transfer;
per-chunk encryption would only add overhead. The dongle buffers up to 4 MB in PSRAM.

| | Bytes (integers big-endian) | |
|---|---|---|
| Control write | `[0x01][id u16][total u32]` | START |
| Control notify | `[0x81][id u16][status]` | START result: 0 or an error code |
| Clipboard write-no-rsp | `[0xC0][id u16][offset u32][ciphertext…]` | chunk, `MTU − 10` bytes of data |
| Control notify | `[0x82][id u16][received u32]` | progress, every 16 KB |
| Control write | `[0x03][id u16]` | END: decrypt and deliver |
| Control notify | `[0x83][id u16][status]` | result: 0 or an error code |
| Control write | `[0x04][id u16]` | CANCEL |

The BLE link layer already retransmits and keeps order, so there are no per-chunk acks:
a chunk whose offset isn't the next expected one marks the transfer broken, and END reports
`0x8B` so the app can resend. A new START or a disconnect drops any unfinished transfer.

## Remote control (trackpad and keyboard)

Content type `x-cb/input` carries a list of ops, replayed as USB keyboard/mouse input. It
always goes to USB HID, even while the desktop agent is running. Integers are big-endian.

| Op | Bytes | |
|---|---|---|
| KEY | `[0x01][mods][keycode]` | tap a HID keycode (Enter, arrows, …) |
| CHAR | `[0x02][mods][ascii]` | tap the key for an ASCII char, plus modifiers (⌘C) |
| MOUSE | `[0x03][buttons][dx i16][dy i16][wheel i8][pan i8]` | relative move with button state |
| TEXT | `[0x04][len u16][utf8…]` | type a string (US layout) |
| CONSUMER | `[0x05][usage u16]` | tap a media key (protocol 5+) |

Modifier bits: Ctrl `0x01`, Shift `0x02`, Alt/Option `0x04`, GUI/Command `0x08`.
Buttons: left `0x01`, right `0x02`, middle `0x04`.
Consumer usages (HID Consumer page `0x0C`, 1–`0x03FF`; others are `0x83`): play/pause
`0xCD`, next track `0xB5`, previous track `0xB6`, volume up `0xE9`, volume down `0xEA`,
mute `0xE2`. The dongle presses the usage, then releases it.

An op the dongle doesn't know rejects the batch with `0x83` (ops before it have already
run), so the app sends CONSUMER only to dongles that report protocol 5 or later
(`DongleVersion.canSendMediaKeys`, `DongleController.canSendMediaKeys`).

The app batches pointer motion every 16 ms and sends these as write-without-response
messages for low latency; errors show up in Device Status. On disconnect the dongle
releases all keys, buttons and media keys. USB exposes one HID interface with three report
IDs (keyboard 1, mouse 2, consumer control 3) to stay within the S3's endpoint budget.

## Dongle name

Content type `x-cb/name` renames the dongle. The payload is the new name: 1–20 bytes of
well-formed UTF-8 with no control characters (otherwise `0x83`). The dongle saves it in
NVS and advertises it from then on (in the scan response and the GAP Device Name). It
needs no computer plugged in. Because it arrives as an encrypted message, only the paired
phone can rename the dongle.

Until it is named, a dongle advertises `ClipBridge-XXXX`, where `XXXX` is the end of its
Bluetooth address, so two new dongles can be told apart.

## Computer → phone

The phone asks for the computer's clipboard; nothing leaves the computer unless it asks.
It needs the desktop agent.

1. The phone sends an encrypted message of type `x-cb/get` whose data is a random 8-byte
   request id. Without an agent the write fails with `0x88`.
2. The dongle asks the agent (`#CB1 GET`, below). The agent answers with the clipboard's
   text (at most 64 KB) or says why there's nothing to send.
3. The dongle encrypts the reply *to* the phone and notifies it on Clipboard Read.

```
plaintext = [request id 8][mime length][mime][data]
header    = [0x02][counter u64 BE]
nonce     = [00 00 00 02][counter u64 BE]        prefix 2 = dongle → app
msg       = header ‖ AES-256-GCM(key, nonce, plaintext, aad = header) ‖ tag
```

Clipboard Read notifications:

| Frame | Meaning |
|---|---|
| `[0xD0][offset u32][bytes]` | part of `msg`, more follows |
| `[0xD1][offset u32][bytes]` | the last part |
| `[0xDE][request id 8][error]` | no reply (`0x8C` empty, `0x8A` too big, `0x8B` the agent didn't answer in 3 s); not encrypted |

**Checking the agent.** `x-cb/ping` works the same way: the phone sends a random 8-byte
request id, the dongle sends `#CB1 PING` to the agent, and the agent's `PONG` comes back
as an encrypted reply whose content type is `x-cb/pong` and whose data is the agent's
identity, e.g. `clipbridge-agent/0.2.0 macos/aarch64`. Without an agent the write fails
with `0x88`; no answer in 3 s gives `0x8B`. It shares the one pending request with
`x-cb/get`. Firmware from before this treats `x-cb/ping` as clipboard content for the agent,
so the phone gets no reply and times out.

The phone checks that the request id inside the decrypted reply is the one it sent, so an
old reply can't be passed off as a new one. The dongle → app counter is reserved in flash
*before* it's used (blocks of 100) and never goes back to 0, not even when the same phone
pairs again: the session key depends only on the two long-term keys, so a repeated counter
would repeat a GCM nonce. If the reservation can't be saved, the dongle doesn't send.

**Running commands.** `x-cb/run` carries `[request id 8][request JSON]` (at most 8 KB of
JSON) on the same path: the dongle sends `#CB1 RUN <request id hex> <base64 JSON>` to the agent,
and the agent's `RUNOUT` comes back as an encrypted reply whose content type is `x-cb/runout`
and whose data is the reply JSON. The phone runs a command as a job (start, then read its
output until it's done). Requests, replies and the safety rules are in
[app-commands.md](app-commands.md).

## Firmware update

The phone sends new firmware as encrypted messages of type `x-cb/ota`, so only the paired
phone can start an update; on top of that the dongle installs only images signed with the
release key compiled into its firmware ([security.md](security.md#firmware-updates)). The
app sends each op as a [chunked transfer](#chunked-transfers), even the small ones, so the
dongle handles it on its worker task. Like `x-cb/name`, it needs no computer plugged in.

A signed firmware file (`.cbfw`, made by [`tools/ota_sign.py`](../tools/ota_sign.py)) is
`manifest ‖ signature ‖ image`:

| Offset | Manifest field (80 bytes, integers big-endian) |
|---|---|
| 0 | `"CBFW"` |
| 4 | format `1`, then 3 zero bytes |
| 8 | image length, u32 |
| 12 | security version, u32 |
| 16 | SHA-256 of the image |
| 48 | firmware version, 32 bytes of UTF-8, NUL-padded (display only) |

The signature is ECDSA P-256 with SHA-256 over the 80 manifest bytes, as `r ‖ s` (64 bytes).
The image is the app binary ESP-IDF builds (`clipbridge.bin`), the same bytes that go into
the update partition.

| Op (payload of `x-cb/ota`) | |
|---|---|
| `[0x01][manifest 80][signature 64]` | BEGIN: check the signature, the security version and the size, then open the free app slot. If the same header is already in progress, resume instead |
| `[0x02][offset u32][bytes]` | DATA: the next part of the image, in order. The app sends 32 KB per op |
| `[0x03]` | FINISH: check the image against the signed SHA-256 and ESP-IDF's own image checks, make it the next boot, restart 1.5 s later |
| `[0x04]` | ABORT: discard the partly written image |

Each op is answered on Transfer Control with `[0x84][status][next u32]` (status 0 or an
[error](#att-application-errors); `next` is how many bytes the dongle has written), followed
by the transfer's usual `[0x83]` result with the same status.

**Resume.** The partly written image stays in RAM state until the dongle restarts or a
different image begins. After a dropped connection the app sends BEGIN again with the same
header and continues from the `next` in the reply. DATA that is already written is
acknowledged without writing it again; DATA at any other offset fails with `0x8F`, and its
reply says where to continue.

**Boot.** The bootloader starts the new image once as *pending verify*. It's kept only if
the crypto self-test passes and Bluetooth starts advertising within 30 s; otherwise, or if it
crashes or resets first, the bootloader goes back to the previous image. Once kept, the
dongle stores the image's security version and refuses lower ones from then on.

## Routing

After decryption, `x-cb/name`, `x-cb/get`, `x-cb/ping`, `x-cb/run` and `x-cb/ota` are handled as above and
`x-cb/input` goes to USB HID.
Everything else goes to the desktop agent if one is present.
Without an agent it types `text/plain` up to 8 KB and rejects anything else (`0x88`/`0x89`).

Test vectors: `tools/gen_test_vectors.py`.

## Desktop agent (USB CDC)

The dongle's CDC serial port carries both its log output and the agent protocol.
Agent lines start with `#CB1 ` and end with `\n`; the agent ignores every other line.
(A second CDC port would exceed the ESP32-S3's USB endpoint budget.)

| Direction | Line | Meaning |
|---|---|---|
| agent → dongle | `#CB1 HELLO <agent>/<version> [capabilities]` | sent every 2 s while the agent runs; `paircode` = it can show the pairing code |
| dongle → agent | `#CB1 READY <firmware version>` | reply to each HELLO |
| dongle → agent | `#CB1 CLIP <id> <mime> <base64>` | set the clipboard: `text/plain`, `text/html`, `image/png`, `image/jpeg` |
| agent → dongle | `#CB1 ACK <id>` / `#CB1 NAK <id> <reason>` | result |
| dongle → agent | `#CB1 GET <request id hex>` | the phone wants this computer's clipboard |
| agent → dongle | `#CB1 CLIPBOARD <request id hex> text/plain <base64>` | the clipboard's text, up to 64 KB |
| agent → dongle | `#CB1 NONE <request id hex> <reason>` | nothing to send: `empty`, `image` (not sent yet), `too-large` |
| dongle → agent | `#CB1 PING <request id hex>` | the phone is checking the agent is there |
| agent → dongle | `#CB1 PONG <request id hex> <agent>/<version> <os>/<arch>` | the answer |
| dongle → agent | `#CB1 PAIRCODE <6 digits>` | show the pairing code in a window |
| dongle → agent | `#CB1 PAIRDONE` | pairing was confirmed or gave up: close that window |
| dongle → agent | `#CB1 RUN <request id hex> <base64 JSON>` | a command request from the phone ([app-commands.md](app-commands.md)) |
| agent → dongle | `#CB1 RUNOUT <request id hex> <base64 JSON>` | its reply, under 60 KB of JSON |

CLIP lines can be megabytes long; the dongle streams them while holding the stdout lock,
so log output never lands inside one. The agent writes CLIPBOARD lines in 4 KB pieces with
short pauses so the dongle's receive buffer keeps up. The agent counts as present for 5 s after its last HELLO. While it's present, decrypted
text goes to the agent instead of being typed, and Device Status reports mode `1`.

The dongle decrypts before handing text to the agent: setting the clipboard needs the
plaintext, and the USB cable is trusted the same way as the keyboard path. A compromised
agent can read what you send, but it can't forge messages to the dongle or learn the session key.
