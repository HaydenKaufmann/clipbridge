# AI chat — design spec

> **Status:** stage 1 is built (Chat, keys, extension and snippet artifacts, and read-only
> tools for clipboards, History and the computer's status, in `app/lib/ai/`). Running
> commands shipped differently from stage 2: apps the AI makes run them through the agent,
> one approval each ([app-commands.md](../app-commands.md)). The terminal shell, files and
> web pages (stages 2–4) are not built.

ClipBridge gets a **Chat** app. You talk to an AI model of your choice. The AI can:

1. make **artifacts** you open in the app: extensions, web pages and snippets;
2. build **clickable, app-like screens**, from native blocks or from HTML;
3. run commands in a **terminal on your computer** and read what they print, with your
   approval for every command.

- [Goals and non-goals](#goals-and-non-goals)
- [How it fits together](#how-it-fits-together)
- [Providers and keys](#providers-and-keys)
- [The Chat app](#the-chat-app)
- [Tools the AI gets](#tools-the-ai-gets)
- [Artifacts](#artifacts)
- [The agent shell](#the-agent-shell)
- [Protocol changes](#protocol-changes)
- [What the AI sees](#what-the-ai-sees)
- [Security](#security)
- [Stages](#stages)
- [Open questions](#open-questions)

## Goals and non-goals

**Goals**

- People bring their own **Claude** (Anthropic) or **OpenRouter** key. There's no ClipBridge
  server and no accounts.
- Built for other people as well as us, so it needs a setup walkthrough, plain-language
  errors and a visible cost for every chat.
- **Nothing runs on the computer without a tap.** Every command and every file write is shown
  first, with Run, Edit and Deny.
- Output streams live to the phone. The AI gets a trimmed version and can ask for more.
- The agent supports macOS, Windows and Linux.
- What the AI makes can be exported to a file or link and imported on another phone. This is
  also the "install an extension from a file or link" feature.

**Not in v1**

- **Cursor.** It has no public chat API. We could reconsider its CLI agent or its
  background-agents API later.
- **Screenshots** of the computer. At ~16 KB/s over Bluetooth they're too slow. They come back
  if we add a direct Wi-Fi link to the agent.
- **Network access** for artifacts and scripts. This keeps today's rule.
- Running AI-made code on the phone outside the existing script and web sandboxes.
- Syncing chats between devices.

## How it fits together

```mermaid
flowchart LR
    subgraph Phone
        C[Chat app] -->|HTTPS, user's key| P[(Claude / OpenRouter)]
        C --> A[Artifacts: extensions, pages, snippets]
        C -->|approved tool calls| T[Tool runner]
    end
    T -->|x-cb/input: type, keys| D[Dongle]
    T -->|x-cb/shell: run, read, files| D
    D -->|USB HID| K[Computer keyboard/mouse]
    D <-->|USB CDC #CB1| G[Agent]
    G <--> S[PTY shell per chat]
    G <--> F[Files in allowed folders]
    D -->|Agent Stream notify| T
```

The phone runs the whole AI loop: it calls the model, shows tool calls, asks for approval,
carries them out and sends the results back. The dongle and the agent never talk to the model.
They only carry out commands the phone sends over the encrypted link, so the trust model stays
the same: **the paired phone is in charge**.

## Providers and keys

One Dart interface, `ChatProvider`, with two implementations. Both send raw HTTPS requests,
because Anthropic has no official Dart SDK.

```dart
abstract interface class ChatProvider {
  Stream<ChatEvent> send(ChatRequest request);   // text deltas, tool calls, usage, stop
  Future<List<ModelInfo>> models();              // id, name, context, $/Mtok in/out
}
```

### Claude (Anthropic)

- `POST https://api.anthropic.com/v1/messages` with headers `x-api-key` and
  `anthropic-version: 2026-10-21`, and `stream: true` (SSE).
- Models offered:

  | Model | Price per million tokens (input / output) |
  |---|---|
  | `claude-opus-5-5` (default) | $4 / $20 |
  | `claude-sonnet-5-5` | $2 / $10 |
  | `claude-haiku-5-5` | $0.10 / $0.50 |

  Refresh the list from `GET /v1/models` and keep a price table in the app as a fallback.
- Effort: a "Thinking" control mapped to `output_config.effort`:

  | Setting | `effort` | Notes |
  |---|---|---|
  | Quick | `low` | |
  | Normal | `medium` | default |
  | Deep | `high` | |

  Send `thinking: {type: "adaptive", display: "summarized"}` so a short "thinking…" summary can
  show while the model works.
- Tools are client tools with JSON schemas and `eager_input_streaming: true`. Artifact content is a
  string (the manifest's JSON), not a nested schema, so it streams as text; it isn't `strict`.
  Large inputs, such as a whole extension, then stream in, and the artifact card can fill in
  live. Every streamed tool input is checked against its schema before anything runs.
- `tool_choice` stays `auto`. The current models reject forced tool choice.
- **Prompt caching:** the tools and system prompt never change, so a `cache_control` breakpoint
  after them caches them. A second, moving breakpoint goes on the latest message. Nothing that
  changes per request (time, battery, connection state) goes before the breakpoints. Live state
  goes into the newest user message instead.
- **Refusals:** check `stop_reason` before reading content. Send the beta header
  `server-side-fallback-2026-07-01` with `fallbacks: "default"`, and show which model actually
  answered.
- Stop reasons to handle: `end_turn`, `tool_use`, `max_tokens` (offer "Continue"), `refusal`
  and `pause_turn`.

### OpenRouter

- `POST https://openrouter.ai/api/v1/chat/completions` in OpenAI format, with
  `Authorization: Bearer <key>` and streaming SSE that ends with `data: [DONE]`.
- Models and prices come from `GET /api/v1/models`. The picker only shows models that support
  tools (`supported_parameters` includes `tools`), so artifacts and the terminal work.
- The same tool definitions, converted to OpenAI's `tools` and `function` shape.
- `usage` in the final chunk gives the token counts for the cost meter.

### Keys and cost

- Keys are kept in the Keychain (iOS) or Keystore (Android), on this device only. They're never
  shown again after you paste them and never sent anywhere except their provider.
- **Setup walkthrough:**
  1. Pick a provider.
  2. Follow a link to make a key.
  3. Paste it.
  4. A test call checks the key and shows its model list.
  5. A plain warning: "You pay your provider for what you use. A long chat with the terminal can
     cost dollars. Each chat shows its cost."
- **Cost meter:** every chat header shows its running total, worked out from `usage` × price.
  For Claude it counts cache reads at their lower rate. In Settings you can set a **per-chat
  cap**, $1 by default. When the next request would pass it, the app asks before sending.

## The Chat app

A new home-screen app with the id `chat`, plus a widget.

**Chat list**

- Each row shows the title (the AI names the chat after the first exchange), the model, the
  cost and the last activity.
- Swipe to delete a chat.

**A chat**

- Messages stream in as Markdown. Code blocks have **Copy** and **Type on computer** buttons.
- Tool calls show as cards:

  | Card | Contents | Actions |
  |---|---|---|
  | Command | the command and its folder | Run / Edit / Deny |
  | Running | live output | Stop, Open terminal |
  | File write | a diff | Write / Deny |
  | Artifact | icon, title and kind | Open, Install / Save |

- A **terminal pane** slides up with the chat's shell output in full colour (ANSI). It's
  read-only in v1, apart from the Stop button.
- The composer has a model picker, the Thinking control, a "Computer" toggle (whether the AI
  gets the terminal and file tools in this chat) and a folder chip (the chat's working folder).

**Widget: Ask AI** (4×1, built)

- A prompt box on the home screen. What's typed starts a new chat with it and opens it.
- Without an AI key, a tap opens AI setup. The standard home screen has it on page one.
- Planned: a 4×2 size that also shows the last chat's newest line or command status.

**Storage**

- Chats live in the existing SQLCipher database, in three new tables:
  - `chats`: id, title, provider, model, folder, cost, created and updated times;
  - `chat_messages`: the provider-neutral JSON, so a chat can change model;
  - `artifacts`: see below.
- Each provider gets back exactly what it sent before. Claude's thinking blocks, for example,
  are stored and sent back unchanged.

## Tools the AI gets

| Tool | Does | Needs | Approval |
|---|---|---|---|
| `create_artifact` | make an extension, a page or a snippet | — | none (saving an artifact doesn't do anything yet) |
| `update_artifact` | replace an artifact's content | — | none; the card shows "updated" |
| `list_artifacts` / `read_artifact` | look at existing artifacts and installed extensions | — | none |
| `read_computer_clipboard` | the text on the computer's clipboard | agent | **each read** (Allow once / Allow in this chat / Don't allow) |
| `read_phone_clipboard` | the text on the phone's clipboard | — | **each read**, same choices |
| `search_history` | History entries, latest first or matching words (20 at most) | — | **first use**, same choices |
| `check_computer` | dongle connected and plugged in, agent running, the computer's OS | dongle | none |
| `run_command` | run a command in this chat's shell | agent | **every time**: Run / Edit / Deny |
| `read_output` | more of a command's output (lines from–to, or matching text) | agent | none |
| `send_keys_to_shell` | Ctrl-C, `q`, or answering a prompt in the running program | agent | **every time** |
| `list_files` / `read_file` | look inside the chat's folder | agent | none, but only inside allowed folders (see below) |
| `write_file` | create or replace a file | agent | **every time**, showing the diff |
| `type_on_computer` | type text or press keys through the dongle (for apps that aren't terminals) | dongle | **every time**, showing exactly what will be typed |

- **Edit** on a command card lets you change the command before it runs. The AI sees what
  actually ran.
- **Deny** sends the AI "The user denied this", plus a reason if you type one.
- The "Computer" toggle removes the agent and dongle tools from the request completely when
  it's off. The model can't call a tool it wasn't given.
- The clipboard and History tools are built (`app/lib/ai/context_tools.dart`). Results are cut to
  20,000 characters and wrapped as data. "Allow in this chat" lasts until the chat closes; it
  isn't saved. Holding a History or Library item offers **Ask AI about this**, which starts a new
  chat with the text quoted in the composer.
- `read_file` returns at most 256 KB and refuses anything binary. `list_files` skips
  `.git`, `node_modules` and anything in `.gitignore`, and says so.

## Artifacts

An artifact is a stored object with these fields: `id`, `chat_id`, `kind`, `title`,
`content` (JSON or text), `version`, `created`, `updated`, and the permissions it was
installed with. Each update keeps the previous version, so a card can show "v3" with an
**Undo**.

### Kinds

| Kind | Content | Opens as |
|---|---|---|
| `extension` | an extension manifest, in today's format (`docs/extensions.md`) | the same install sheet as the Store: permissions, then Install. It's marked **Made with AI**, not Store-signed |
| `page` | one HTML document (inline CSS and JS, at most 512 KB) | full screen in a sandboxed web view |
| `snippet` | text or code, with a language | the Library, ready to type or copy |

**Extension artifacts** are checked against the same JSON schema and layout check the Store
uses before the card offers Install. When a check fails, the error goes straight back to the
AI as the tool result, and it usually fixes the problem in its next turn. Installed AI-made
extensions sit next to Store ones and can be updated by the same chat. If the AI's new
version asks for more permissions, the app asks again.

An installed AI-made app has a **Fix in chat** button in its header. It opens the chat that
made it (found from the artifact whose manifest has the app's id) with the composer ready:
`The "<app>" app (artifact <id>) didn't work as expected: `. The prompt tells the AI to read
that artifact, work out why and update it. The checks also reject button labels too long for
their button (see `docs/extensions.md`), steering the AI to `info` and `note` blocks, and
require a 4×1 widget: one row of the app's most-used buttons, so every AI-made app can sit on
the home screen.

### Native and HTML screens

Two ways to build a screen:

- **Native blocks:** the AI arranges the existing blocks (buttons, trackpad, keyboard,
  lists…). Native screens look right, work offline and are easy to check.
- **A new `page` block** embeds HTML inside an extension page, for when native blocks aren't
  enough. A whole HTML artifact is the same thing at full screen.

### The web sandbox

HTML pages and `page` blocks run in `webview_flutter` with these rules:

- **No network.** The page is loaded from a string with a strict CSP:
  `default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:`.
  On top of that, a navigation delegate blocks every request that isn't the page itself.
- No access to cookies, storage, files or the camera. Each load starts with a fresh,
  non-persistent store.
- **The `cb` bridge:** a JavaScript channel gives the page the same frozen `cb` object as
  extension scripts (`type`, `keys`, `mouse`, `wait`, `ducky`, `storage`, `ask`, `choose`,
  `confirm`, `notify`).
  - Each call goes through the existing `ExtensionScriptHost`, so the permission checks and
    limits are the same code.
  - Pages get **no terminal and no file access**, as decided.
- The permissions a page uses are found the same way as for scripts: from the `cb.*` calls in
  its source, plus a check on every call. They're shown when you first save or open the page.

### Sharing

- **Export** an artifact or AI-made extension to a `.clipbridge` file (JSON with a format
  version), shared through the system share sheet. A `clipbridge://import?d=<base64url>` link
  works for small ones.
- **Import** from a file (open in ClipBridge), a link, or a paste. Imports always show
  "**Not from the Store — check what it can do**" with the permission list before installing.
- No signature checks. Imports are treated like AI-made extensions: same sandbox, same
  per-call checks.

## The agent shell

The Rust agent (`agent/`) gains a shell and file service. It is **off by default**, because the
agent is installed today just for the clipboard.

```
clipbridge-agent shell enable --folder ~/code      # turns it on, adds an allowed folder
clipbridge-agent shell folders                     # list / add / remove allowed folders
clipbridge-agent shell disable
```

- Settings live in `~/.config/clipbridge/agent.toml` (on Windows, `%APPDATA%\ClipBridge\`).
- When the shell is off, the phone shows "The shell is off on this computer. Run
  `clipbridge-agent shell enable` there." That error message is the only reply.

### Shells

- **One PTY per chat**, using `portable-pty`: a real PTY on macOS and Linux, ConPTY on Windows.
  The shell is your login shell: zsh or bash, or PowerShell on Windows. It starts in the chat's
  folder, which has to be inside an allowed folder.
- **The shell lives as long as the chat is open on the phone.** It's closed on request, or
  after 30 minutes without the phone (configurable), and when the agent stops. Dev servers it
  started are stopped with it.
- **Telling when a command ends:**
  1. The agent runs each command followed by a marker carrying a random token and the exit
     code:
     - zsh/bash: `; printf '\033]133;D;%s;<token>\007' $?`
     - PowerShell: the same, using `$LASTEXITCODE`
  2. It hides the marker from the output.
  3. When the marker arrives, the command is finished and the agent has its exit code.
- **Long-running commands:** `run_command` waits up to `wait_seconds` (default 20, maximum 120).
  If the command is still running after that, the result says "still running" with the output
  so far. A dev server keeps running, and the AI can read its output later or stop it.
- **Ring buffer:** each shell keeps its last 2 MB of output, numbered by line, for
  `read_output`.

### Files

- `list_files`, `read_file` and `write_file` resolve paths with symlinks followed, and refuse
  anything outside the allowed folders.
- Writes are atomic (write to a temp file, then rename) and keep the old copy as
  `<file>.clipbridge-bak` until the next write.
- A write carries a hash of the file it expects to replace. If the file has changed since the
  AI read it, the write is refused.

### Start at login

The agent already starts at login through launchd on macOS. This adds:

- **Windows:** the per-user `Run` key (done with Computer Setup; a scheduled task needs admin).
- **Linux:** an XDG autostart entry (done; a `systemd --user` unit often can't reach the clipboard).

Both are set up with `clipbridge-agent install`.

## Protocol changes

### Phone → dongle → agent

A new encrypted message type, `x-cb/shell`, carries a JSON request. The dongle doesn't read it:
it routes it to the agent the same way it routes clipboard content (error `0x88` if there's no
agent). On the serial line it's written as:

```
#CB1 SHELL <base64 json>
```

| `op` | Fields | Reply |
|---|---|---|
| `open` | `chat`, `cwd`, `phone_salt` (16 random bytes) | `opened` with `dongle_salt`, or an error |
| `run` | `chat`, `id`, `command`, `wait_seconds` | output frames, then `done` (exit code) or `running` |
| `input` | `chat`, `bytes` (e.g. `\u0003`) | — |
| `read` | `chat`, `id`, `from`, `to` or `grep` | `lines` |
| `close` | `chat` | `closed` |
| `ls` / `read_file` / `write_file` | `chat`, `id`, `path`, … | `result` or `error` |

The agent answers with `#CB1 SHELLOUT <base64 json>` lines, written in 4 KB pieces like
`CLIPBOARD` lines today.

### Dongle → phone

Today's dongle → phone path is request-and-reply only (`x-cb/get` → one Clipboard Read reply
within 3 s). A shell needs replies the phone didn't ask for, arriving for minutes at a time, so:

- **A new characteristic, `Agent Stream` (`0x0005`, notify).** Each notification is a frame of
  an encrypted message, using the same `0xD0`/`0xD1` framing as Clipboard Read.
- **A stream key per shell, not the long-term counter.** Today's dongle → phone counter is
  reserved in flash in blocks of 100. Streaming tens of frames a second would wear the flash
  out. Instead:
  1. On `open` the phone sends `phone_salt` and the dongle picks `dongle_salt` (16 random bytes
     each).
  2. Both derive `stream_key = HKDF-SHA256(session_key, phone_salt ‖ dongle_salt, "cb shell v1")`.
  3. Frames are numbered from 0 in RAM.
  4. The phone checks the numbers only ever go up.

  The two random salts make a repeated key, and so a repeated nonce, practically impossible,
  without any flash writes.
- **Flow control:** Bluetooth carries roughly 16 KB/s. The agent merges output into frames of up
  to 2 KB every 50 ms. When more than 64 KB is waiting to go to the phone, it replaces the
  middle with `[… 3,412 lines not sent; ask to read them]`. The full text stays in the ring
  buffer.

### Capabilities

- The agent's hello becomes `HELLO clipbridge-agent/<version> caps=clip,get,shell,fs`, and the
  dongle remembers the list.
- Device Status gains a byte of capability bits, so the app can grey out the Computer toggle
  with a reason ("agent not running" / "agent too old" / "shell is off").
- The firmware version is bumped. Since it's a protocol change, it needs testing on the real
  dongle, not just host tests (see the lesson in `ble_clipboard.c`).

## What the AI sees

- **The system prompt** (it never changes, so it's cached) covers:
  - what ClipBridge is;
  - the artifact kinds, with the extension schema in short form;
  - the `cb` API;
  - "every command is approved by the user; prefer small, safe steps";
  - "say what you're about to do in one line before a tool call".
- **Live context** goes in each new user message, never in the system prompt: dongle connected
  or not, agent capabilities, the computer's OS and shell (from `open`), and the chat's folder.
  Built so far: a `<computer>` note (a `ContextPart`, sent as text but never shown in the user's
  bubble) with connection, USB, agent and OS from the agent's ping. It's only added when it
  differs from the last one in the chat, so it doesn't cost tokens on every message.
- **Command results** give the AI the exit code, the time taken, the last 200 lines, and up to
  50 earlier lines matching `error|fail|warn|exception|traceback`. Colour codes are stripped. A
  note gives the total line count, so the AI knows it can use `read_output`.
- **Long chats:** for Claude, turn on server-side compaction (beta) at about 150K tokens; for
  OpenRouter, a "Summarise and continue" button. The cost cap still applies.

## Security

| Risk | What protects you |
|---|---|
| The AI is tricked by text it reads (terminal output, a file, a web page an artifact shows) into running something harmful | Every command, key press and file write needs your tap, with the exact text shown. Tool results are marked as data in the system prompt. The AI can't approve anything itself. |
| An AI-made extension or page misbehaves | The same sandbox as Store scripts: no network, no timers, a frozen `cb`, permission checks on every call, a 5 s watchdog. Pages also run under a no-network CSP and a navigation block. |
| An imported file is malicious | Marked "Not from the Store"; the permission review is the same as for AI-made extensions. |
| A leaked API key | Keychain/Keystore, this device only. Sent only to its provider over HTTPS and never logged. A cost cap per chat. |
| Someone else uses the shell | Only the paired phone can send `x-cb/shell` (it's encrypted and authenticated). The shell is off until turned on at the computer. Files are limited to allowed folders. |
| Another program on the computer reads the serial port | The agent opens the port non-exclusively (so `flash.sh` works), so another process running as you could read commands and output. Such a process could already read your files. We note this in `security.md` and consider an exclusive-open option. |
| Long output costs a lot | Trimmed results, a cost meter, a per-chat cap. |

Chats are stored in the encrypted database with history. Deleting a chat deletes its messages.
Artifacts that are installed or saved stay.

## Stages

Each stage is its own PR, tested on its own.

**1. Chat, keys and artifacts** (app only)

- `ChatProvider` for Claude and OpenRouter, with streaming, tools, caching, refusals and usage.
- Key setup, the cost meter and the cap.
- The Chat app and its storage; the artifact tools.
- Extension artifacts with schema and layout checks and Install; snippets saved to the Library.
- Tests: SSE parsing from recorded streams, tool-input validation, cost maths, artifact checks,
  widget tests of the cards. No live API calls in CI.

**2. Agent shell** (agent, firmware, app)

- The `x-cb/shell` route, the Agent Stream characteristic, the stream key and capabilities.
- Agent PTY shells on macOS, Windows and Linux; `shell enable`; markers; the ring buffer; flow
  control.
- App: `run_command`, `read_output` and `send_keys_to_shell`; approval cards; the terminal pane.
- Tests: Rust unit tests for the protocol, markers and trimming; firmware host tests for the
  routing and stream crypto (new test vectors in `tools/gen_test_vectors.py`); a hardware test.

**3. Files and typing**

- `list_files`, `read_file` and `write_file` (with diffs, hashes and backups);
  `type_on_computer`.

**4. Pages, widget, sharing, polish**

- The web sandbox with the `cb` bridge, `page` artifacts and the `page` block.
- The Chat widget.
- Export and import (file, link, paste).
- Start at login on Windows and Linux.
- Setup walkthrough polish.

## Open questions

1. **Default model for new users.** Opus 5.5 is the most capable; Haiku 5.5 costs about 1/40
   as much. Suggestion: Opus 5.5 with effort `medium`, with Haiku shown as the cheap choice in
   the setup walkthrough.
2. **Approval shortcuts later?** For example, "allow read-only commands like `ls` and
   `git status` in this chat". v1 asks for everything, as decided.
3. **Shell output when the phone is away.** If the app goes to the background, BLE disconnects
   and the shell keeps running. On reconnect the phone asks for what it missed with `read`.
   Is that enough, or should the agent pause notifications until the phone is back?
4. **Windows marker reliability.** PowerShell prompts and ConPTY rewrite output. This may need
   PowerShell's own prompt hook instead of an appended command, to be checked on Windows early
   in stage 2.
5. **Android.** The web view and Keystore should work, but the app hasn't run on Android yet.
