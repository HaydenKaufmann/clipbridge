# Extensions and the Store

The app ships with Remote, Clipboard (which holds the history) and Library. Everything else
comes from the **Store** as an *extension*: an app with its own page and,
optionally, home screen widgets.

Status (November 2026): the catalogue is signed and downloaded from the
public repository `HaydenKaufmann/clipbridge-extensions`; a signed snapshot
is bundled with the app for first launch and offline. Extensions can carry a
sandboxed JavaScript script that their buttons call (see [Scripts](#scripts)).
Scripts come only from the signed catalogue for now.

The exact format is [`extension.schema.json`](extension.schema.json),
generated from the app (`app/lib/store/extension_schema.dart`), so it lists
exactly the blocks, icons and keys the app knows. Regenerate it with
`UPDATE_SCHEMA=1 flutter test test/extension_schema_test.dart` (in `app/`)
after changing any of those, and copy it to the catalogue repository.

## What an extension is

A JSON manifest. It's declarative on purpose: an extension is made of the
same blocks as the app's own pages, so anyone (or, later, an assistant in
the app) can write one, and it can be checked before it's installed.

```json
{
  "id": "media-presenter",
  "name": "Media & Presenter",
  "version": "1.2.0",
  "author": "ClipBridge",
  "summary": "One line for the store list.",
  "description": "A paragraph for the extension's page.",
  "category": "presentation",
  "icon": "slides",
  "accent": "tertiary",
  "permissions": ["pressKeys", "mouse"],
  "changelog": [{ "version": "1.2.0", "notes": "Player controls." }],
  "page": { "title": "MEDIA", "sections": [ ... ] },
  "widgets": [
    {
      "id": "slides",
      "name": "Slides",
      "description": "Previous and next.",
      "sizes": ["2x1", "4x1", "2x2"],
      "blocks": [ ... ]
    }
  ],
  "script": "async function next() { await cb.keys('right'); }"
}
```

| Field | Notes |
| --- | --- |
| `id` | Lower case letters, digits, `.`, `_`, `-`; 2 to 64 characters. Also the app's id and its page's id. Mustn't clash with a built-in app (`keys_mouse`, `clipboard`, `history`, `dongles`, `store`, `settings`). |
| `version` | Dotted numbers. A higher version in the catalogue shows as an update. |
| `category` | `productivity`, `media`, `developer`, `presentation` or `utilities`. |
| `icon` | A pixel icon (`app/lib/home/pixel_icons.dart`: `keyboard`, `mouse`, `clipboard`, `history`, `dongle`, `gear`, `store`, `bookmark`, `duck`, `slides`, `deck`, `pointer`, `star`, `terminal`, `play`, `blank`) or any page icon name (`app/lib/workspace/icons.dart`). |
| `accent` | `primary`, `secondary`, `tertiary`, `error` or `neutral`: theme roles, so it follows the user's theme. |
| `page` | A page in the layout format ([design notes](design/modular-frontend.md)): header actions and sections of blocks. |
| `page.tabs` | Optional: up to 8 pages within the app, shown as tabs under the header (`[{"id": "git", "title": "GIT", "icon": "code"}]`). Each section names its tab with `"tab": "git"`; a section naming none shows on the first. Swiping changes tab unless a tab has a fill block. |
| `widgets` | Each is some blocks drawn inside a home tile. Sizes: `2x1`, `3x1`, `4x1`, `2x2`, `4x2`, `4x4` (an icon, `1x1`, always exists). A block's `span` is in the tile's own columns; a lone block fills the tile. |
| `permissions` | See below. |
| `script` | Optional JavaScript (64 KB at most) that `script` buttons call. See [Scripts](#scripts). |

### Commands

An extension can list commands to run on the computer (`commands`), approved at install, and
call them from its script with `cb.run(id, args)`; `cb.report({...})` shows a tidy result in
its `output` block. See [app-commands.md](app-commands.md).

### Labels, explanations and notes

A button's label shrinks (from 12 pt to 9 pt) before it's cut off. What fits
in full, on a small phone: 15 characters on a 2-column button, 28 on 3, 40 on
4; 12 on a 1-column 2-row button and 30 on a 2-column 2-row one. A 1-column
1-row button shows only its icon. AI-made extensions with longer labels fail
the checks.

Explain with words instead: a button's `info` setting (400 characters) is
shown when the button is held, and a `note` block (`title`, `text` and an
optional `code` line that copies when tapped) explains a page or a command.

## Permissions

Shown before install. The app adds whatever the blocks show the extension
does, so a manifest can't hide a capability by leaving it out:

| Permission | Comes from |
| --- | --- |
| `typeText` | buttons with text steps, send clipboard, compose, the live keyboard, library lists, `cb.type` |
| `pressKeys` | buttons with key steps, the key bar, library lists, `cb.keys` |
| `mouse` | trackpad, mouse buttons, `cb.mouse` |
| `runDucky` | DuckyScript import, `cb.ducky` |
| `readClipboard` | get computer clipboard |
| `runScript` | a `script` |

For a script, the app reads which `cb` methods it mentions. It also checks
every call while the script runs, so a call the script hides
(`cb['ty' + 'pe']`) is refused unless the permission was declared.

## Installing

- Installed manifests are kept on the phone (shared preferences,
  `installed_extensions_v1`), so they work offline and outlive the catalogue.
- Installing puts the icon on every layout's home screen, in the first gap.
- Changes the user makes to an extension's page are kept in their layout,
  like any app's. Uninstalling removes the tiles and those changes.

## The catalogue

- **Where.** Extensions live as JSON files in the public repository
  `HaydenKaufmann/clipbridge-extensions` (`extensions/<id>.json`). Pull
  requests are how extensions are submitted; CI checks each one against the
  schema plus rules the schema can't express (file name matches the id, no
  clash with a built-in app, unique block ids, 64 KB at most).
- **Signing.** On every push to `main`, CI builds an index
  (`{"format": 1, "sequence": <unix seconds>, "extensions": [...]}`), signs it
  with Ed25519, and publishes the envelope
  (`{"format": 1, "keyId", "payload", "signature"}`) to the `dist` branch. The
  private key is the `CATALOGUE_SIGNING_KEY` secret of the repository's
  `catalogue-signing` environment; the only other copy is offline with the
  maintainer (`~/.clipbridge/catalogue-signing-key`).
- **The app** (`app/lib/store/catalogue_signing.dart`, `extension_store.dart`)
  downloads `https://raw.githubusercontent.com/HaydenKaufmann/clipbridge-extensions/dist/catalogue.json`
  over HTTPS (at most 4 MB, 15 s), checks the signature against the public
  keys built into it (`trustedCatalogueKeys`, by key id, so the key can be
  rotated through an app update), and refuses an index whose sequence is
  lower than the newest it has accepted, so an old signed catalogue can't be
  replayed. The last good one is saved on the phone; it checks again after 6
  hours, when the Store opens (if 5 minutes have passed), or on pull to
  refresh. If the store can't be reached it keeps what it has and says so.
- **Snapshot.** `app/assets/store/catalogue.json` is a signed envelope
  bundled with the app for first launch. Refresh it before a release by
  copying the published one:
  `curl -fsSL <the URL above> -o app/assets/store/catalogue.json`.

## Scripts

A script is JavaScript that buttons on the extension's page or widgets call:

```json
{ "id": "next", "module": "action_button",
  "settings": { "label": "Next", "action": { "type": "script", "call": "next", "args": [1] } } }
```

```js
async function next(step) {
  await cb.keys('right');
  return 'Moved on';          // a string shown to the user, optional
}
```

Declare callable functions with `function` (or `const f = async () => …`);
`call` is the name, `args` up to 8 JSON values passed to it.

### Sandbox

- Each tap runs in a fresh engine (JavaScriptCore on iOS, QuickJS on
  Android) in its own isolate: no state carries over between runs except
  `cb.storage`.
- There is no network (`fetch`, `XMLHttpRequest`, `WebSocket`), no timers,
  no modules and no access to the app, the library or the history. The only
  way out is `cb`, and the app checks every call.
- One script runs at a time. While it runs, its button shows a spinner and a
  tap stops it. A run that computes for 5 seconds without calling `cb`
  (an endless loop) is stopped. Waiting on `cb` (a prompt, `cb.wait`)
  doesn't count.
- If the script throws, the user sees the extension's name and the message.

### The `cb` API

Every method returns a promise, so use `await`. A call the app refuses
(no permission, not connected, a bad argument) rejects with a message.

| Call | Does | Needs |
| --- | --- | --- |
| `cb.type(text)` | Types text on the computer (4000 characters at most per call). | `typeText` |
| `cb.keys(...combos)` | Presses key combinations in turn, e.g. `cb.keys('cmd+space')`, `cb.keys('ctrl+c', 'return')`. Modifiers: `cmd` (`command`, `win`, `super`, `meta`), `ctrl`, `alt` (`option`), `shift`. Keys: a printable character, `return`, `esc`, `tab`, `space`, `delete`, `fwd-delete`, arrows (`left` …), `home`, `end`, `page-up`, `page-down`, `f1` to `f12`. Up to 32 per call. | `pressKeys` |
| `cb.wait(ms)` | Pauses, 10 s at most per call. | |
| `cb.mouse.move(dx, dy)` | Moves the pointer by up to 2000 points each way. | `mouse` |
| `cb.mouse.click(button)` | Clicks `'left'` (default), `'right'` or `'middle'`. | `mouse` |
| `cb.mouse.scroll(lines)` | Scrolls; positive is down. | `mouse` |
| `cb.ducky(script)` | Plays DuckyScript (the subset the library imports). | `runDucky` |
| `cb.storage.get(key)` / `.set(key, value)` / `.remove(key)` | The extension's own JSON values on the phone, 64 KB in all. Removed on uninstall. | |
| `cb.ask(prompt, {placeholder, initial})` | Asks for text; resolves to it, or `null` if cancelled. | |
| `cb.choose(prompt, choices)` | A list of up to 50 choices; resolves to the chosen one or `null`. | |
| `cb.confirm(prompt)` | Continue / Cancel; resolves to `true` or `false`. | |
| `cb.notify(message)` | A short notice on the phone. | |
| `cb.agent.status()` | `{connected, agent}`: whether a paired dongle is connected, and whether it reports the desktop agent running. | |
| `cb.agent.ping()` | Asks the agent to answer: `{ms, version, os, identity}`. Rejects when it isn't running or doesn't answer. Needs firmware with `x-cb/ping`. | |
| `console.log(...)` | Debug output (in the app's log). | |

Prompts are headed "<extension> asks", so a script can't pass its question
off as the app's.

### Why it's narrow

Apple allows downloaded JavaScript run by JavaScriptCore as long as it
doesn't change what the app is. So scripts decide *what to send to the
computer*, and ask the user things, but can't change how the app behaves.
Network access, installing a script from a file or link, and an assistant
that writes extensions are later steps.

The code: `app/lib/scripts/` (`script_engine.dart` is the sandbox,
`script_host.dart` the `cb` calls and their checks, `script_runner.dart` the
buttons and prompts).
