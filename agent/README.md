# ClipBridge agent

A small desktop program that sets your computer's clipboard from the ClipBridge dongle,
and hands it to your phone when you ask.

Without it, the dongle **types** text as a USB keyboard (plain text up to 8 KB, US layout).
With it, content goes **straight onto the clipboard**: instant, nothing typed into the
focused window, any Unicode text, long text and images.

| Content type | Clipboard result |
|---|---|
| `text/plain` | text |
| `text/html` | HTML (no plain-text alternative) |
| `image/png`, `image/jpeg` | image (decoded to RGBA) |

It also works the other way: when you tap **GET FROM COMPUTER** in the app, the agent
sends this computer's clipboard text (up to 64 KB) back to your phone, encrypted by the
dongle. It only sends when the paired phone asks. Images aren't sent to the phone yet.

## Install

```bash
cargo install --path agent        # from the repository root; installs to ~/.cargo/bin
clipbridge-agent install          # macOS: start now and at every login
```

## Usage

```
clipbridge-agent [command] [--verbose]

  run         Run in the foreground (default)
  install     Start automatically at login (macOS)
  uninstall   Stop starting at login (macOS)
  --verbose   Also print the dongle's log output
```

Running in the foreground looks like this:

```
ClipBridge agent 0.1.0 started
Connected to ClipBridge on /dev/cu.usbmodem14C19F5151642 (firmware 24be9f2)
Clipboard mode is on: text from your phone goes to this clipboard.
Clipboard set: 4180 characters of text
Clipboard set: 1920×1280 image (536 KB image/jpeg)
```

It never logs the content itself, only its size and type.

`install` writes `~/Library/LaunchAgents/com.clipbridge.agent.plist` (RunAtLoad, KeepAlive)
pointing at the current executable and logging to `~/Library/Logs/clipbridge-agent.log`.
Install from `~/.cargo/bin`, not from a `target/` folder you might delete.

## How it works

1. Finds the dongle's serial port by USB VID `0x303a` / PID `0x4005`.
2. Opens it at 115200 baud **without an exclusive lock**, so `firmware/flash.sh` can still
   reboot and reflash the dongle while the agent runs.
3. Sends `#CB1 HELLO clipbridge-agent/<version>` immediately and every 2 s. While HELLOs keep
   coming, the dongle sends content here instead of typing it; 5 s after the last one it
   goes back to typing.
4. For each `#CB1 CLIP <id> <mime> <base64>` line: decodes, sets the clipboard, replies
   `#CB1 ACK <id>` or `#CB1 NAK <id> <reason>`.
5. Ignores every other line (the dongle's log), or prints it with `--verbose`.
6. On any error — dongle unplugged, reflashed — waits 1 s and reconnects.

Protocol details: [docs/protocol.md](../docs/protocol.md#desktop-agent-usb-cdc).

## Source map

| File | What it does |
|---|---|
| `src/main.rs` | CLI, port discovery, the connect/read loop, `set_clipboard()` per content type |
| `src/protocol.rs` | `#CB1` line parsing and formatting, with unit tests |
| `src/launchd.rs` | macOS start-at-login (`install` / `uninstall`); stubs elsewhere |

## Development

```bash
cargo clippy --all-targets
cargo test                  # protocol tests
cargo test -- --ignored     # writes a test image to your real clipboard
cargo build --release
```

## Platforms

Developed and tested on **macOS**. `serialport` and `arboard` support Windows and Linux too,
so the agent should build and run there; `install`/`uninstall` currently only exist for macOS.
On Linux with X11, the agent must keep running for pasted content to stay available (it
does, as a long-running process).
