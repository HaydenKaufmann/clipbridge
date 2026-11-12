# Troubleshooting

Find the symptom, try the fixes in order. For deeper digging see
[development.md](development.md#debugging).

- [Dongle and USB](#dongle-and-usb)
- [Bluetooth and the app](#bluetooth-and-the-app)
- [Pairing](#pairing)
- [Sending](#sending)
- [Trackpad and keyboard](#trackpad-and-keyboard)
- [Agent](#agent)
- [Building](#building)

## Dongle and USB

**The computer doesn't react at all after plugging in / flashing.**
macOS is probably waiting for approval. Look for *"Allow accessory to connect?"* (also in
Notification Center) and click **Allow**. `ioreg -p IOUSB -w0 | grep ClipBridge` shows
`!registered, !matched` while it waits.

**Keyboard Setup Assistant wants me to press the key next to Shift.**
Close it. macOS falls back to ANSI (US), which is what the dongle types. To change it later:
System Settings → Keyboard → Keyboard Type.

**`flash.sh` says "No ESP32-S3 found".**
Use a data cable, not a charge-only one. If the firmware is wedged, hold **BOOT** while
plugging the dongle in (bootloader mode), then run `./flash.sh` again.

**`flash.sh`: "Bootloader port didn't appear".**
The 1200-baud reboot didn't take — usually because the firmware crashed or another program
holds the port. Unplug, hold BOOT, plug in, release, run `./flash.sh`.

**Flashing fails with "chip stopped responding".**
That's the 460800-baud problem on native USB; `flash.sh` uses 115200. If you're calling
esptool yourself, pass `-b 115200`.

**The log console shows nothing.**
The dongle only logs while the port is open, and boot messages happen before you can attach.
Opening the port prints a one-line status summary; if even that's missing, another program
(often the agent) is reading the port. Stop it or use `clipbridge-agent --verbose`.

## Bluetooth and the app

**ClipBridge doesn't appear in iPhone Settings → Bluetooth.**
Expected. iOS only lists certain device types there; the ClipBridge app (or nRF Connect)
finds it.

**The app stays on "Looking for your dongle…".**
1. Is the dongle powered (plugged into a computer or a USB charger)?
2. Is the **antenna** attached? Without it range is a few centimetres.
3. Is another phone or nRF Connect connected to it? The dongle accepts one connection at a
   time.
4. Toggle the phone's Bluetooth off and on.

**"Couldn't load history".**
The history database failed to open. Reinstalling the app clears it (and the history).

**Status shows "Bluetooth is off" but it's on.**
The app hasn't been granted Bluetooth: Settings → Apps → ClipBridge → Bluetooth.

## Pairing

**"Hold the dongle's BOOT button for 2 seconds…" when tapping Continue.**
The pairing window wasn't open. Hold BOOT (the **B** button, not **R**) until the light
blinks slowly, then tap Continue within 60 seconds.

**No code appears on the computer.**
The dongle types it into whatever is focused. Click into an empty text field first. If the
dongle isn't plugged into a computer, the code only appears on the phone and in the log.

**"The dongle wasn't confirmed in time".**
After the codes appear, short-press BOOT within 60 seconds (while the light is solid).

**"The dongle's reply didn't match its commitment".**
Something altered the pairing exchange. Don't pair; move away and try again. If it repeats,
reflash the dongle.

**"Dongle is now paired with a different phone".**
Another phone paired with this dongle (pairing replaces the old phone). Pair again from
this phone.

## Sending

**"Not connected to a paired dongle. Saved to history."**
The text is in history; tap it to send once the strip says **Ready**.

**"The dongle isn't plugged into a computer."**
The dongle is powered (e.g. from a USB charger or a sleeping computer's port) but no
computer has set it up as a USB device. Plug it into the computer you want to send to, and
wake that computer if it's asleep.

**"That's too long to type…" / "Images need the ClipBridge agent…"**
Without the agent, the dongle can only type text up to 8 KB. Install and start the agent.

**"The dongle has a different pairing with this phone — pair again" / "Not paired" after updating**
Each pairing has its own key, and pairings made before firmware and app both had this change
can't be used. Update both, then pair again.

**"The dongle couldn't decrypt the message. Try pairing again."**
The two sides' keys don't match — e.g. the dongle was factory-reset or re-paired with another
app install. On the dongle list, ⋯ → Forget, then tap the dongle under Nearby to pair again.

**Images take a long time.**
Known: about 16 KB/s today, so a 500 KB photo takes ~30 s. Screenshots are usually much
smaller. The full log on the dongle list shows the measured speed.

**Accented letters and emoji come out as `?`.**
When typing (no agent), the dongle uses a US keyboard layout and ASCII only. With the agent,
text goes via the clipboard and any characters work.

**Text is typed with wrong characters (e.g. `z` and `y` swapped).**
The computer's keyboard layout isn't US. Either switch the input source to US while using
ClipBridge, or use the agent.

## Trackpad and keyboard

**The pointer is too fast or too slow.**
macOS's pointer speed setting applies (System Settings → Mouse). The app's own factor is
`sensitivity` in `app/lib/remote/remote_input.dart`.

**Scrolling goes the wrong way.**
Scrolling follows macOS's *Natural scrolling* setting (System Settings → Mouse), which applies
to the dongle like any mouse.

**A mouse button seems stuck after the phone disconnected.**
The dongle releases all buttons and keys on disconnect. If something is still stuck, click
once on the computer's own trackpad.

**Typing does nothing.**
Tap the ⌨ button so the phone keyboard is open, and make sure the strip says Ready. Remote
input always goes through the USB keyboard, even with the agent running.

## Agent

**The app still says "types on computer" with the agent running.**
1. Run `clipbridge-agent` in a terminal: it should print `Connected to ClipBridge on …`.
2. Only one agent can use the port; `pkill clipbridge-agent` and start one.
3. If it says "Waiting for the ClipBridge dongle", macOS may be waiting for *Allow accessory*.

**`clipbridge-agent install` worked but it isn't running after login.**
Check `~/Library/Logs/clipbridge-agent.log`. If you installed from a `cargo build` folder
and later rebuilt or deleted it, reinstall with `cargo install --path agent` and run
`clipbridge-agent install` again.

**"Couldn't set clipboard: can't decode image".**
The image data was corrupted or in an unsupported format (PNG and JPEG are supported).

## Building

**ESP-IDF: `unterminated #if` in `x509_crt_bundle.S`, or `ldgen` failing.**
The project path has a space. Build with `./flash.sh` (or `idf.py -B ~/esp/builds/clipbridge build`),
and keep `CONFIG_MBEDTLS_CERTIFICATE_BUNDLE=n` in `sdkconfig.defaults`.

**ESP-IDF: `idf.py: command not found` / `No module named 'rich'`.**
Run `. ~/esp/esp-idf/export.sh`; if that fails, run
`python3 ~/esp/esp-idf/tools/idf_tools.py install-python-env`.

**A setting in `sdkconfig.defaults` has no effect.**
`firmware/sdkconfig` takes precedence. Delete it and rebuild.

**Xcode: "Signing for Runner requires a development team" / no team selected.**
See [getting-started.md](getting-started.md#one-time-setup), step 4.

**`flutter run` hangs after "Installing…".**
Xcode is older than the phone's iOS. Use `flutter build ios --release` and
`xcrun devicectl device install app …`, or update Xcode.

**The app can't find a characteristic after a firmware update.**
iOS caches the dongle's GATT table. Toggle the phone's Bluetooth off and on.
