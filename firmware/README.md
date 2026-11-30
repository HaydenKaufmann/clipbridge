# ClipBridge firmware

ESP-IDF firmware for the **Seeed XIAO ESP32-S3** that turns it into the ClipBridge dongle:
a Bluetooth LE peripheral on one side, a USB keyboard + mouse + serial port on the other.

- Toolchain: **ESP-IDF v5.5.1**, target `esp32s3`
- Components: NimBLE (BLE host), esp_tinyusb `^3.0.0` (USB device), mbedTLS 3.6 (crypto)
- Hardware used: native USB, BLE radio, 8 MB octal PSRAM, BOOT button (GPIO0), user LED (GPIO21)

See [docs/architecture.md](../docs/architecture.md#firmware) for the task layout and
[docs/protocol.md](../docs/protocol.md) for the wire formats.

## Build and flash

```bash
./flash.sh            # build, flash, open the log console (Ctrl+] to exit)
./flash.sh monitor    # just the log console
```

The script builds in `~/esp/builds/clipbridge` because ESP-IDF can't handle the space in the
project path. It finds the dongle by USB ID and, if ClipBridge firmware is running, reboots it
into the bootloader with a **1200-baud touch** on its serial port — no BOOT button needed.

Manual equivalent:

```bash
. ~/esp/esp-idf/export.sh
idf.py -B ~/esp/builds/clipbridge build
cd ~/esp/builds/clipbridge && python -m esptool --chip esp32s3 -p <bootloader port> -b 115200 write_flash @flash_args
```

After the first flash, updates can also come from the iPhone app over Bluetooth, signed with
the release key: see [docs/development.md](../docs/development.md#firmware-updates). Dongles
flashed before that feature need one more `./flash.sh` for the two-slot partition table
([`partitions.csv`](partitions.csv)) and the rollback-capable bootloader.

## Source map

| File | What it does |
|---|---|
| [`main/main.c`](main/main.c) | Startup order; `deliver_message()` decrypts and hands the payload to the router; Device Status |
| [`main/router.c`](main/router.c) | Parses `[mime][data]`; routes to the agent, the keyboard or the input handler; runs trackpad/keyboard ops. Hardware-free, unit-tested |
| [`main/ble_clipboard.c`](main/ble_clipboard.c) | GATT services (Clipboard `0x1000`, Crypto `0x1001`), advertising, notifications, fast-link request |
| [`main/pairing_core.c`](main/pairing_core.c) | Commit/reveal state machine, BOOT timing, timeouts, session key, block-reserved replay counter, LED pattern. Hardware-free, unit-tested |
| [`main/pairing.c`](main/pairing.c) | Wraps the core with a lock, NVS storage, the BOOT button, the LED and a polling task |
| [`main/cb_crypto.c`](main/cb_crypto.c) | X25519, commitment, pairing code, HKDF, AES-GCM, and `cbc_selftest()` against [`tools/test_vectors.json`](../tools/test_vectors.json) |
| [`main/transfer_core.c`](main/transfer_core.c) | Chunked transfers: START/chunk/END/CANCEL and reassembly. Hardware-free, unit-tested |
| [`main/transfer.c`](main/transfer.c) | Wraps the core with PSRAM allocation and the worker task |
| [`main/ota_core.c`](main/ota_core.c) | Firmware updates over BLE: signature and security-version checks, in-order writes, resume, image hash. Hardware-free, unit-tested |
| [`main/ota.c`](main/ota.c) | Wraps the core with `esp_ota_*` writes, the stored security version, the reboot and the boot self-check that keeps or rolls back a new image |
| [`main/ota_key.c`](main/ota_key.c) | Public key updates must be signed with (`tools/ota_sign.py`) |
| [`main/usb_keyboard.c`](main/usb_keyboard.c) | USB descriptors (HID kbd+mouse, CDC), the HID task, CDC receive, 1200-baud bootloader entry |
| [`main/hid_order.c`](main/hid_order.c) | Keeps key presses in order with text still being typed, so a macro's ENTER lands after its STRING. Hardware-free, unit-tested |
| [`main/agent_link.c`](main/agent_link.c) | `#CB1` line protocol with the desktop agent; streams large `CLIP` lines |
| [`main/cb_protocol.h`](main/cb_protocol.h) | Shared wire constants: error codes, opcodes, content types |
| [`main/cb_log.h`](main/cb_log.h) | `ESP_LOGx` on the device, no-ops in host builds |
| [`host_test/`](host_test/) | Unit tests for the hardware-free modules, run on a laptop and in CI (see [docs/development.md](../docs/development.md#firmware-unit-tests)) |
| [`sdkconfig.defaults`](sdkconfig.defaults) | Config that matters (below); `sdkconfig` is generated from it |
| [`flash.sh`](flash.sh) | Build, bootloader entry, flash, monitor |

## Unit tests

```bash
cmake -S host_test -B ../build/host_test && cmake --build ../build/host_test
ctest --test-dir ../build/host_test --output-on-failure
```

137 tests for the router, key ordering, chunked transfers, the pairing state machine, the replay counter and
crypto, built with AddressSanitizer and UBSan. No board needed.

## Configuration (`sdkconfig.defaults`)

| Setting | Why |
|---|---|
| `CONFIG_ESP_CONSOLE_UART_DEFAULT` | the native USB belongs to TinyUSB; logs are redirected to the CDC port at runtime |
| `CONFIG_TINYUSB_HID_COUNT=1`, `CONFIG_TINYUSB_CDC_ENABLED`, `CDC_COUNT=1` | the composite device |
| `CONFIG_BT_NIMBLE_*` | peripheral role only, 1 connection, 517-byte MTU, device name "ClipBridge" |
| `CONFIG_MBEDTLS_HKDF_C`, `..._CURVE25519_ENABLED`, `..._GCM_C` | the crypto suite |
| `CONFIG_MBEDTLS_CERTIFICATE_BUNDLE=n` | no TLS here, and its assembly file breaks on paths with spaces |
| `CONFIG_SPIRAM`, `..._MODE_OCT`, `..._USE_CAPS_ALLOC` | 8 MB PSRAM for transfers, used only when asked for explicitly |

After editing `sdkconfig.defaults`, delete `sdkconfig` so it's regenerated.

## Runtime behaviour

**LED** (GPIO21, orange): off normally; slow blink = pairing window open; fast blink =
exchanging keys; solid = waiting for the confirming BOOT press.

**BOOT button** (GPIO0): a dongle with no pairing keeps its pairing window open by itself;
hold 2 s to open a 60 s window to pair again. Short-press to confirm a pairing while the
LED is solid.

**NVS** (namespace `cbpair`): `dev_priv`, `peer_pub`, `counter` (replay-counter reservation).
Flashing doesn't erase NVS, so pairings survive firmware updates.

**USB identity**: VID `0x303a` (Espressif), PID `0x4005`; product "ClipBridge Dongle". The ROM
bootloader appears as PID `0x1001`.

**Log console**: opening the CDC port prints
`ClipBridge: crypto self-test …, USB …, agent …, pairing state …, app …, counter …, PSRAM free … KB`.
