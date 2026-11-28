# Getting started

From a clean Mac to sending your first clipboard. Tested on an Apple Silicon Mac with
macOS 15, Xcode 16, and an iPhone 16 Pro on iOS 26.

- [What you need](#what-you-need)
- [1. Install the toolchains](#1-install-the-toolchains)
- [2. Build and flash the dongle](#2-build-and-flash-the-dongle)
- [3. Build and install the app](#3-build-and-install-the-app)
- [4. Pair](#4-pair)
- [5. Install the desktop agent (optional)](#5-install-the-desktop-agent-optional)
- [Using ClipBridge](#using-clipbridge)
- [Updating and resetting](#updating-and-resetting)

## What you need

**Hardware**

- **Seeed Studio XIAO ESP32-S3** (the plain one or the Sense variant; both have 8 MB PSRAM
  and native USB). Attach the small external **antenna** to its U.FL connector — without it,
  Bluetooth range is a few centimetres.
- A **USB-C data cable** (some cables are charge-only).
- An **iPhone**. The app is Flutter, but only iOS has been tested.
- A **Mac** for building. The dongle itself works with any computer.

**Accounts**

- An **Apple ID in Xcode**. A paid Apple Developer account lets builds stay installed for a
  year; a free one works but builds expire after 7 days.

## 1. Install the toolchains

### Homebrew packages

```bash
brew install cmake ninja dfu-util ccache cocoapods
brew install --cask flutter
```

### ESP-IDF 5.5

```bash
mkdir -p ~/esp && cd ~/esp
git clone -b v5.5.1 --depth 1 --recursive --shallow-submodules https://github.com/espressif/esp-idf.git
cd esp-idf && ./install.sh esp32s3
```

This downloads about 1.5 GB. If it's interrupted, re-running `./install.sh esp32s3` resumes;
if `export.sh` later complains about a missing Python module (`rich`), finish the Python
environment with:

```bash
cd ~/esp/esp-idf && python3 tools/idf_tools.py install-python-env
```

Load the environment in any shell where you build firmware (`flash.sh` does this for you):

```bash
. ~/esp/esp-idf/export.sh
```

### Flutter and Xcode

```bash
flutter doctor
```

The Xcode line should be ✓. Android can stay ✗ unless you want to build for Android.

### Rust (for the agent)

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
```

## 2. Build and flash the dongle

Plug the XIAO into the Mac. A brand-new or Arduino-flashed board shows up as
`/dev/cu.usbmodem…` (the ESP32-S3's built-in USB-Serial/JTAG).

```bash
cd firmware
./flash.sh
```

`flash.sh`:

1. builds into `~/esp/builds/clipbridge` — **not** `firmware/build`, because ESP-IDF breaks on
   the space in the "ESP Clipboard" folder name;
2. finds the dongle by USB ID, and if it's already running ClipBridge firmware, reboots it into
   the bootloader by opening its serial port at 1200 baud (no BOOT button needed);
3. flashes at 115200 baud (faster rates drop out on the S3's native USB);
4. opens the log console. Press **Ctrl+]** to exit.

On the console you should see a line like:

```
ClipBridge-1A2B: firmware v0.3.0 (ota_0), crypto self-test passed, USB attached, agent absent, pairing state 0, … PSRAM free 8189 KB
```

**First connection on macOS.** After the first flash the dongle re-appears as a new USB device
("ClipBridge Dongle", a keyboard + mouse + media keys + serial port). Firmware that adds HID
reports (media keys came in protocol 4) asks again:

1. Click **Allow** on *"Allow accessory to connect?"*.
2. If **Keyboard Setup Assistant** asks you to press the key next to Shift, just close it.
   macOS then assumes a US (ANSI) layout, which is what the dongle types.

macOS asks again whenever the USB description changes (e.g. after a firmware update that
adds a USB function).

`./flash.sh monitor` opens the log console without building or flashing.

## 3. Build and install the app

### One-time setup

1. **Add your Apple ID**: Xcode → Settings → Accounts → **+**.
2. **Connect your iPhone** by cable, unlock it, tap **Trust This Computer**.
3. **Turn on Developer Mode** on the phone: Settings → Privacy & Security → Developer Mode
   (the phone restarts). The option may only appear after the phone has been connected to
   Xcode once.
4. **Set the signing team and bundle ID**: open `app/ios/Runner.xcworkspace` in Xcode, select
   **Runner** (top of the file list) → **TARGETS: Runner** → **Signing & Capabilities**:
   - check **Automatically manage signing** and choose your **Team**;
   - change **Bundle Identifier** from `com.haydenkaufmann.clipbridge` to something of your own
     (bundle IDs are unique across all of Apple).

   Do the same for **TARGETS: ShareExtension** (same team; bundle ID = yours +
   `.ShareExtension`).
5. **Register the App Group** the app and the share extension use to hand text over. For
   each of **Runner** and **ShareExtension**: Signing & Capabilities → **App Groups**. If you
   changed the bundle ID, replace `group.com.haydenkaufmann.clipbridge` with `group.` + your
   bundle ID (in both targets), and set the **Runner** project's **Build Settings →
   CLIPBRIDGE_APP_GROUP** to the same. If the group shows in red, tick it or press the ↻
   button so Xcode registers it with your account. You only do this once; `flutter build`
   can't register it from the command line (it fails with *"Provisioning profile … doesn't
   match the entitlements file's value for the com.apple.security.application-groups
   entitlement"* until you do).

   App Groups need a paid Apple Developer account. With a free one, delete the
   ShareExtension target and the App Groups capability; the Shortcuts action still works.

   If the team doesn't stick, set `DEVELOPMENT_TEAM` for the Runner and ShareExtension
   targets in `app/ios/Runner.xcodeproj/project.pbxproj`.

### Build and install

```bash
cd app
flutter pub get
flutter build ios --release
xcrun devicectl list devices                      # note your iPhone's Identifier
xcrun devicectl device install app --device <identifier> build/ios/iphoneos/Runner.app
xcrun devicectl device process launch --device <identifier> com.your.bundleid
```

> `flutter run` may hang at the install step when Xcode is older than the phone's iOS
> (e.g. Xcode 16.0 with iOS 26). Installing with `devicectl` as above works regardless;
> updating Xcode brings back `flutter run` and hot reload.

### iOS permissions

- **Bluetooth**: allow when the app asks.
- **Paste**: iOS asks *"Allow Paste?"* every time the app reads the clipboard. To stop the
  prompt: Settings → Apps → ClipBridge → **Paste from Other Apps → Allow**.

## 4. Pair

You pair once per phone/dongle; after that the app reconnects and resumes encryption on
its own.

1. Click into an **empty text field** on the computer the dongle is plugged into (a TextEdit
   document is ideal) — the dongle will type its code there.
2. Open the app. It opens on your list of dongles; the new one shows under **Nearby** (as
   `ClipBridge-XXXX`). Tap it.
3. Hold the dongle's **BOOT** button (labelled **B**, not **R**) for **2 seconds** until the
   orange light **blinks slowly**. Then tap **Continue**. You have 60 seconds.
4. The phone shows a 6-digit code; the computer gets
   `ClipBridge pairing code: 123456`. The light turns **solid**.
5. If the codes match: **short-press BOOT** once, then tap **Codes match**.
   If they don't match, tap **Don't match** — something may be interfering.

The app moves on to its first page (**Remote**, in the layout it comes with). From now on it
reconnects to this dongle by itself and opens straight there; the status strip on the
**Clipboard** tab says **Ready · types on computer**.

## 5. Install the desktop agent (optional)

Without the agent, the dongle types text. With it, text and images go straight onto the
clipboard, nothing is typed into the focused window, and long text and images work.

```bash
cargo install --path agent     # installs clipbridge-agent into ~/.cargo/bin
clipbridge-agent install       # macOS: start now and at every login
```

The app's strip changes to **Ready · sends to computer clipboard** within a few seconds.

| Command | Does |
|---|---|
| `clipbridge-agent` | run in the foreground (`--verbose` also shows the dongle's log) |
| `clipbridge-agent install` | install a launchd agent that starts at login and restarts if it exits |
| `clipbridge-agent uninstall` | stop it and remove the launchd agent |

Its log is at `~/Library/Logs/clipbridge-agent.log`. Stop the agent and the dongle goes
back to typing within 5 seconds.

## Using ClipBridge

**Dongle list** (what the app opens on)

- **Your dongles**: the ones this phone has paired with, with their names. Tap one to connect;
  tap the one marked **In use** to go back into the app. **⋯** renames it, picks its layout
  (see [Make it yours](#make-it-yours)) or forgets it.
- The **layouts** button at the top holds your layouts and their themes.
- **Nearby**: new dongles in range. Tap one to connect and pair with it.
- Below that: the connected dongle's status (computer plugged in, typing or clipboard mode),
  **Pair again** / **Forget**, recent activity with the full log, and **Clear history**.

Once a paired dongle is connected the app opens on its first page. In the layout the app
comes with (**Classic**) the tab bar along the bottom has four tabs; you can change all of
them, see [Make it yours](#make-it-yours).

**Remote**

- **Trackpad**: one finger moves; tap clicks; two-finger tap right-clicks; two-finger drag
  scrolls (following macOS's natural-scrolling setting).
- **Left / Right buttons**: hold Left and move on the pad to drag.
- **⌨** opens the phone keyboard; what you type is typed on the computer live.
- **Key row**: tap ⌘ ⌃ ⌥ ⇧ then a key or letter for a shortcut (⌘C, ⌘Tab, ⌘Space…);
  esc, tab, arrows, delete, home/end and page up/down tap once.

**Library**: named text, shortcuts (one key combo) and macros (keys, text and pauses in
order). Tap an item to send or play it; **⋯** edits it.

**Clipboard**

- **Send clipboard** sends whatever you last copied: text, or an image if there's no text.
  The button shows progress for large items.
- **✏️** opens a box to type something to send.
- **History**: pinned items first, then recent. Tap to send again; tap the pin to pin;
  swipe left to delete (with Undo); long-press for copy-to-phone, pin and delete. Search
  matches word prefixes and ignores accents. Images aren't kept in history.
- The status strip at the top opens the dongle list.

**Dongle** goes back to the dongle list to switch dongles, pair another or see the log. The
connection stays up until you pick a different dongle. On Android, Back does the same.

### Make it yours

The tabs are pages you can change, and the set of them is a **layout**.

- **Edit a page**: hold its tab (or tap **edit this page** in its **?** help). Every block gets
  an outline; tap one for its menu: settings, width and height, move earlier or later,
  remove. Each section has a bar with its own menu (move, dock to the bottom, remove), and
  **+** buttons add header buttons, blocks or whole sections. **DONE** when you're finished.
- **Tool buttons** do one thing when tapped: run a library item, press keys and type text
  (their own steps), send or get the clipboard, open the compose box, or switch page. A
  button for a Face ID-locked library item asks for Face ID and doesn't show the item's
  name unless you label it yourself.
- **The bar above the tabs** while editing: **undo**, the **theme**, this page's
  **settings** (name, header, background, accent colour, icon, move, duplicate, delete, copy
  as text) and **add a page** (blank, a copy, from a template, or pasted).
- **Layouts**: the layouts button on the dongle list. Make a new one from a template
  (Classic, Clipboard only, Presenter, Developer, Trackpad), from blank, or by copying one;
  rename, duplicate, make it the default, or delete it. Dongles without a layout of their
  own use the default; pick one for a dongle from **⋯ → Layout** on the dongle list.
- **Themes**: Pixel Indigo, Terminal, Amber, Paper, High Contrast, or your own colour; light,
  dark or as the phone is; pixel or plain headings. Each layout has its own.
- **Backing up and sharing**: **Copy as text** on a layout (or a page) puts it on the
  clipboard; paste it into ClipBridge on another phone with **+ → Paste from the clipboard**,
  or open a saved file. Before anything is imported you see what each of its buttons
  presses and types. Buttons that ran library items come in needing setting up, since
  library items stay on the phone they were saved on.

Edits are saved as you make them. Undo goes back up to 50 steps until the app closes.

**Send from other apps**

- **Share sheet**: select text (Notes, Safari, Mail…), tap **Share → ClipBridge**. On a web
  page with nothing selected, it sends the page's address. ClipBridge opens, connects and
  types it; a banner at the top shows progress. The first time, ClipBridge may be under
  **More** in the share sheet's app row; drag it forward to keep it handy.
- **Shortcuts, Siri and the Action Button**: the **Type on computer** action (search
  "ClipBridge" in Shortcuts) takes text and types it. *"Type on computer with ClipBridge"*
  asks Siri for the text. For the Action Button: Settings → Action Button → **Shortcut** →
  pick a shortcut that uses the action, e.g. *Get Clipboard → Type on computer*.

Shared text isn't saved: it goes to the computer and is gone, unless you tap **Keep in
history** on the banner. If the dongle isn't reachable within 30 seconds the banner says so,
with **Retry**. Text shared while the app never opened is dropped after 5 minutes rather than
typed later by surprise.

### DuckyScript

The import button (file icon) in the Library header turns a DuckyScript into a macro: paste
it, or open a `.txt` file from the Files app. The parsed steps are listed as you go, then
open in the item editor; nothing is saved until you tap **Save** there, and an import is
never played on its own. The phone does the parsing; the dongle only ever sees the
resulting key presses, sent to your own paired dongle when you tap the macro.

| DuckyScript | Becomes |
|---|---|
| `STRING text` | a text step |
| `STRINGLN text` | a text step ending in a newline |
| `ENTER`, `TAB`, `ESC`, `SPACE`, `BACKSPACE`, `DELETE`, `UP`/`UPARROW` (and the other arrows), `HOME`, `END`, `PAGEUP`, `PAGEDOWN`, `F1`–`F12` | a key step |
| `GUI r`, `CTRL ALT t`, `CTRL-SHIFT ESC` (`GUI`/`COMMAND`/`WINDOWS`, `CTRL`/`CONTROL`, `ALT`/`OPTION`, `SHIFT`) | a key step with modifiers; letters are the key, so `GUI R` is ⌘R |
| `MEDIA_PLAYPAUSE`, `MEDIA_NEXT`, `MEDIA_PREV`, `MEDIA_VOLUMEUP`, `MEDIA_VOLUMEDOWN`, `MEDIA_MUTE` (or Hak5's `MK_PP`, `MK_NEXT`, `MK_PREV`, `MK_VOLUP`, `MK_VOLDOWN`, `MK_MUTE`) | a media key step, on its own line with no modifiers; needs dongle firmware on protocol 4 or later |
| `DELAY ms` | a wait; anything over 5 s becomes several 5 s waits (60 s at most) |
| `DEFAULT_DELAY ms` | a wait between every later command |
| `REPEAT n` | the previous command, n more times |
| `REM …` | ignored; a `REM` at the top names the macro |

Anything else (variables, `IF`/`WHILE`, functions, `ATTACKMODE`, extensions, `HOLD`/`RELEASE`,
`STRING` blocks, other keys) refuses the whole script with the line number, e.g. `Line 4:
variables aren't supported`. Nothing is imported partially. An import is capped at 1000
steps.

**Copy as DuckyScript** in a macro's or shortcut's ⋯ menu puts it on the phone clipboard as
DuckyScript, with its name as a `REM` line. Importing that gives the same macro back, except
that neighbouring text steps join into one and a lone character key (no modifiers) comes back
as text.

## Updating and resetting

**Update firmware from the app** (dongles on protocol 3 or later; older ones show a note
asking for one USB flash instead): on the dongle screen, **update firmware**, pick the
firmware (bundled with the app, the latest GitHub Release, or a `.cbfw` file), then
**Install**. It takes about a minute; keep the app open and the phone near the dongle. If
the connection drops, the app picks up where it stopped. The dongle checks that the firmware
is signed with the ClipBridge release key, restarts into it, and goes back to the old
firmware by itself if the new one doesn't start properly. Pairing and the dongle's name are
kept. See [development.md](development.md#firmware-updates) for making signed files.

**Update firmware over USB**: `cd firmware && ./flash.sh`. Pairing survives (it's in NVS,
which flashing doesn't touch).

> **One more USB flash for dongles from before app updates.** Updating from the app needs a
> new partition layout (two firmware slots) and a new bootloader, which only a USB flash can
> install. Run `./flash.sh` once; it notices the old `firmware/sdkconfig` and moves it aside
> to `sdkconfig.pre-ota` so the new layout applies. Pairing and the name survive, since NVS
> stays where it was. After that, updates can come from the app.

**Update the app**: rebuild and reinstall as in step 3. Pairing and history survive.

One exception: the update that gave each pairing its own session key (protocol "session v2")
can't use pairings made before it. After updating both the firmware and the app past it,
pair once more (hold BOOT for 2 s, then **Pair** in the app).

**Forget a pairing on the phone**: on the dongle list, **⋯** next to the dongle → **Forget**.

**Factory-reset the dongle** (new device key, no pairing):

```bash
. ~/esp/esp-idf/export.sh
python -c "import serial; serial.Serial('/dev/cu.usbmodem<ClipBridge port>', 1200).close()"
python -m esptool --chip esp32s3 -p /dev/cu.usbmodem101 erase_flash   # the bootloader port
cd firmware && ./flash.sh
```

(If the dongle isn't responding, hold BOOT while plugging it in to get the bootloader port.)
Then pair again; the app's old entry for that dongle no longer matches and it asks to pair.
