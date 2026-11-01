# ClipBridge agent

Sets this computer's clipboard from the ClipBridge dongle. Without it, the dongle
types text as a USB keyboard; with it, text lands on the clipboard instantly and
nothing is typed into the focused window.

```bash
cargo install --path agent          # puts clipbridge-agent in ~/.cargo/bin
clipbridge-agent                    # run in the foreground (add --verbose for dongle logs)
clipbridge-agent install            # macOS: start at login (log: ~/Library/Logs/clipbridge-agent.log)
clipbridge-agent uninstall
```

The protocol is in `docs/protocol.md`. The agent doesn't lock the serial port, so
`firmware/flash.sh` works while it's running.
