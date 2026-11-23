# Extensions and the Store

The app ships with Keys & Mouse, Clipboard and History. Everything else
comes from the **Store** as an *extension*: an app with its own page and,
optionally, home screen widgets.

Status (November 2026): the catalogue is signed and downloaded from the
public repository `HaydenKaufmann/clipbridge-extensions`; a signed snapshot
is bundled with the app for first launch and offline. Running extension
scripts comes next.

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
  "script": "optional JavaScript, not run yet"
}
```

| Field | Notes |
| --- | --- |
| `id` | Lower case letters, digits, `.`, `_`, `-`; 2 to 64 characters. Also the app's id and its page's id. Mustn't clash with a built-in app (`keys_mouse`, `clipboard`, `history`, `dongles`, `store`, `settings`). |
| `version` | Dotted numbers. A higher version in the catalogue shows as an update. |
| `category` | `productivity`, `media`, `developer`, `presentation` or `utilities`. |
| `icon` | A pixel icon (`app/lib/home/pixel_icons.dart`: `keyboard`, `mouse`, `clipboard`, `history`, `dongle`, `gear`, `store`, `bookmark`, `duck`, `slides`, `deck`, `pointer`, `star`, `terminal`, `play`, `blank`) or any page icon name (`app/lib/workspace/icons.dart`). |
| `accent` | `primary`, `secondary`, `tertiary`, `error` or `neutral`: theme roles, so it follows the user's theme. |
| `page` | A page in the layout format (`docs/modular-frontend.md`): header actions and sections of blocks. |
| `widgets` | Each is some blocks drawn inside a home tile. Sizes: `2x1`, `3x1`, `4x1`, `2x2`, `4x2`, `4x4` (an icon, `1x1`, always exists). A block's `span` is in the tile's own columns; a lone block fills the tile. |
| `permissions` | See below. |
| `script` | Kept but not run yet; shown as "Runs its own script". |

## Permissions

Shown before install. The app adds whatever the blocks show the extension
does, so a manifest can't hide a capability by leaving it out:

| Permission | Comes from |
| --- | --- |
| `typeText` | buttons with text steps, send clipboard, compose, the live keyboard, library lists |
| `pressKeys` | buttons with key steps, the key bar, library lists |
| `mouse` | trackpad, mouse buttons |
| `runDucky` | DuckyScript import |
| `readClipboard` | get computer clipboard |
| `runScript` | a `script` |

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

## Scripts, next

JavaScript in a sandbox, with a small API along the lines of
`cb.type(text)`, `cb.keys(combo)`, `cb.mouse(...)` and `cb.storage`. Apple
limits downloaded code that changes what an app does, so for App Store
builds the API stays narrow: scripts decide *what to send to the computer*,
not how the app behaves.
