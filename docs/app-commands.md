# Commands in apps

How apps run commands on the computer: approval, protocol and app side. Needs agent 0.3.0
or later and firmware with `x-cb/run`.

Apps — mostly ones Chat makes — can run commands on the computer, read what they print,
and show the result as a tidy report, with the raw output a tap away and a button that takes
it back to the chat.

## Two ways to run

| | **Agent** (reliable) | **Typed** (fallback) |
|---|---|---|
| How | The desktop agent runs the command itself and the phone reads its output | The dongle types the command into the terminal window in front, then selects all, copies, and reads the clipboard back through the agent |
| Needs | Agent 0.3.0+ with the shell turned on (`clipbridge-agent shell enable`), firmware with `x-cb/run` | Any agent (to read the clipboard back), a terminal window focused on the computer |
| Exit code | Yes | Yes, from an end marker it types after the command |
| Long output | Up to 2 MB kept, read in pieces | Whatever the terminal's scrollback holds |
| Breaks when | — | Someone types or clicks on the computer meanwhile, the terminal isn't focused, the prompt is busy, scrollback was cleared, the OS's select-all shortcut differs |

The agent is the default and **much more reliable**. Typed mode is only used when an app's
user picks it, or when the agent can't run commands and the user agrees to the fallback on
the prompt that explains why ("the shell is off on this computer", "the agent is too old").
The app says which way each run went.

## Approval

An app lists its commands in its manifest:

```json
"commands": [
  { "id": "status", "title": "Git status", "run": "git -C {repo} status --short --branch" },
  { "id": "test", "title": "Run tests", "run": "npm test", "cwd": "~/code/web", "timeout": 600 }
]
```

- **At install**, the permission screen shows every command's exact text. Installing grants
  them (a new permission, `runCommands`). After that a button runs one with one tap.
- **`{placeholders}`** are filled from the script's arguments. Values are quoted for the
  computer's shell (`'…'` for sh/zsh/bash, `'…'` with `''` for PowerShell), so a value
  can't add a second command.
- **Anything else** a script builds (`cb.shell(text)`) shows its exact text and waits for
  **Run** every time.
- An update that changes the commands asks again, like any new permission.
- On the computer the shell is **off until turned on there**:
  `clipbridge-agent shell enable [--folder PATH]…`. Commands start in an allowed folder (the
  home folder if none are listed); a `cwd` outside them is refused.

## Protocol

A new encrypted message type, `x-cb/run`, travels the same request/reply path as `x-cb/get`
and `x-cb/ping` (`docs/protocol.md`): each request is answered within 3 s, so the phone runs a
command as a **job** and polls it.

```
phone → dongle   x-cb/run   [request id 8][request JSON]
dongle → agent   #CB1 RUN <request id hex> <base64 request JSON>
agent → dongle   #CB1 RUNOUT <request id hex> <base64 reply JSON>
dongle → phone   x-cb/runout reply (encrypted, like x-cb/clipboard)
```

| Request | Reply |
|---|---|
| `{"op":"status"}` | `{"ok":true,"shell":true,"os":"macos","shellPath":"/bin/zsh","folders":["/Users/me/code"]}` |
| `{"op":"start","cmd":"…","cwd":"…","timeout":600}` | `{"ok":true,"job":"j7"}` |
| `{"op":"read","job":"j7","from":0}` | `{"ok":true,"out":"…","next":5120,"done":false,"exit":null,"secs":1.4}` |
| `{"op":"stop","job":"j7"}` | `{"ok":true}` |

- Errors: `{"ok":false,"error":"shell-off"|"folder"|"busy"|"no-job"|"bad-request", "message":"…"}`.
- `out` is at most 32 KB of output (stdout and stderr together, UTF-8) from byte `from`.
  A job keeps its last 2 MB; reading from before that returns `"skipped":<bytes>`.
- Commands run with stdin closed, through `$SHELL -lc` (zsh/bash) or
  `powershell -NoProfile -Command` on Windows. At most 4 run at once; `timeout` (default
  300 s, at most 3600) kills one. Finished jobs are forgotten after 10 minutes.
- The phone polls about twice a second while a job runs.

## In the app

- **`cb.run(id, args)`** runs a listed command and resolves to
  `{ok, exit, output, mode, secs, truncated}` (`ok` is exit code 0). While it runs, the
  page's Output block shows it live.
- **`cb.shell(text)`** runs anything, after asking.
- **`cb.report({...})`** shows a report in the Output block:
  `{title, status: 'ok'|'warn'|'error'|'info', summary, sections: [{title, lines, kv, table: {columns, rows}}]}`.
  A function that returns such an object shows it the same way.
- **The Output block** (`output`, full width) shows the latest run: title, status, time and
  how it ran; the report; **Raw output** (monospace, copyable); and, for AI-made apps,
  **Send to chat**, highlighted when the run failed. The last 5 runs are a tap away.
- **Send to chat** opens the app's chat with the report and the output's last 4 KB in the
  composer, so you choose to send it.
