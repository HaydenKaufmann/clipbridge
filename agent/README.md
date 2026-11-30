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

From the phone: open **Computer Setup** (installed with the app) and tap **Install**.
The dongle opens a terminal and types the one-line installer, which downloads the agent
from the latest [release](https://github.com/HaydenKaufmann/clipbridge/releases), checks
its SHA-256 against the release's `SHA256SUMS`, puts it in `~/.local/bin` and runs
`clipbridge-agent install`. No administrator rights needed; run it again to update.

Or type it yourself:

```bash
# macOS and Linux
curl -fsSL https://github.com/HaydenKaufmann/clipbridge/releases/latest/download/install.sh | sh
```

```powershell
# Windows (PowerShell); installs to %LOCALAPPDATA%\ClipBridge
irm https://github.com/HaydenKaufmann/clipbridge/releases/latest/download/install.ps1 | iex
```

The scripts are [`install.sh`](install.sh) and [`install.ps1`](install.ps1); every release
carries a copy, so the installer always matches the binaries beside it.

From source:

```bash
cargo install --path agent        # from the repository root; installs to ~/.cargo/bin
clipbridge-agent install          # start now and at every login
```

## Usage

```
clipbridge-agent [command] [--verbose]

  run         Run in the foreground (default)
  install     Start now and at every login
  uninstall   Stop, and don't start at login
  shell enable [--folder PATH]...
              Let your phone's apps run commands here (in PATH, or your home folder)
  shell disable
  shell status
  version     Print the version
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

`install` points at the current executable, so install from a stable place (`~/.cargo/bin`,
or where the installer puts it), not from a `target/` folder you might delete. None of these
need administrator rights:

| | Starts at login with |
|---|---|
| macOS | `~/Library/LaunchAgents/com.clipbridge.agent.plist` (RunAtLoad, KeepAlive), logging to `~/Library/Logs/clipbridge-agent.log` |
| Windows | the `ClipBridgeAgent` value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`; built without a console window |
| Linux | `~/.config/autostart/clipbridge-agent.desktop`, so it runs inside the desktop session and can reach the clipboard |

Only one copy runs at a time (it holds `127.0.0.1:47191`); a second one says so and exits.
It answers the app's ping (`#CB1 PING`) with its version and OS.

## Running commands for apps

Apps on the phone can run commands they listed when you installed them, and read what they
print ([docs/app-commands.md](../docs/app-commands.md)). This is **off until you turn it on
here**:

```
clipbridge-agent shell enable                      # commands may start in your home folder
clipbridge-agent shell enable --folder ~/code      # or only in these folders
clipbridge-agent shell disable
```

The setting lives in `agent.json` in `~/Library/Application Support/clipbridge/` (macOS),
`%APPDATA%\clipbridge\` (Windows) or `~/.config/clipbridge/` (Linux), and takes effect without
a restart. Commands run through your login shell (`$SHELL -lc`, or PowerShell on Windows) with
no input, at most 4 at once, each stopped after its timeout (5 minutes unless the app says
otherwise, an hour at most). Each keeps its last 2 MB of output for the phone to read.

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
| `src/autostart.rs` | start at login (`install` / `uninstall`) on macOS, Windows and Linux |
| `src/pair_popup.rs` | shows the pairing code in a small window, with each OS's own tools |
| `install.sh`, `install.ps1` | the one-line installers, attached to every release |
| `src/shell.rs` | `shell enable`, and the command jobs apps run (`#CB1 RUN`), with unit tests |

## Development

```bash
cargo clippy --all-targets
cargo test                  # protocol tests
cargo test -- --ignored     # writes a test image to your real clipboard
cargo build --release
```

## Platforms

Developed and tested on **macOS**. It also builds for Windows and Linux (tagged releases
include binaries for both), and `install`/`uninstall` work there too: the per-user Run key
on Windows, an XDG autostart entry on Linux. Those two have had little testing.
On Linux with X11, the agent must keep running for pasted content to stay available (it
does, as a long-running process).
