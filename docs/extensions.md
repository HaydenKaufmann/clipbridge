# Extensions and the Store

The app ships with Keys & Mouse, Clipboard and History. Everything else
comes from the **Store** as an *extension*: an app with its own page and,
optionally, home screen widgets.

Status (November 2026): the Store UI works against a sample catalogue
bundled with the app (`app/assets/store/catalogue.json`). Fetching a signed
catalogue from GitHub, and running extension scripts, come next.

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

## The catalogue, next

Planned: extensions live as JSON files in a GitHub repository. CI checks
each one (the same checks as `test/layout_io_test.dart`'s "store catalogue"
group), builds an index, and signs it; the app fetches the index, checks the
signature against a key built into the app, and only then shows it.
Pull requests to that repository are how people submit extensions.

## Scripts, next

JavaScript in a sandbox, with a small API along the lines of
`cb.type(text)`, `cb.keys(combo)`, `cb.mouse(...)` and `cb.storage`. Apple
limits downloaded code that changes what an app does, so for App Store
builds the API stays narrow: scripts decide *what to send to the computer*,
not how the app behaves.
