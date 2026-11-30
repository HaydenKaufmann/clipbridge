# Modular frontend — design notes

> **Status: built** (PR #18, then reworked). This is the plan and progress log kept while
> building it, so parts describe steps that were later replaced: the tab bar became the
> iPhone-style home screen (see *Home screen* below). The layout format itself (pages,
> sections, blocks, themes) is still current. For using it, see
> [Make it yours](../getting-started.md#make-it-yours).

## Goal

Replace the fixed REMOTE / LIBRARY / CLIPBOARD tabs with an app the user puts
together themselves: **pages** they name and order, each made of **blocks**
(a trackpad, a key bar, a "send clipboard" button, a macro button, a history
list…) picked from a catalogue, arranged on a grid, and configured. Ready-made
**templates** give a good starting point, and the first one rebuilds today's
app exactly, so nobody's app changes until they decide to change it.

What stays as it is: everything under the UI — BLE, pairing, crypto, firmware
updates, the encrypted database, the library and macro runner, and the
Riverpod controllers. The dongle list (`DonglesScreen`) also stays a fixed
screen outside the user's pages; it's about connecting, not using.

## Terms

| Term | Meaning |
|---|---|
| **Module** | A kind of block, defined in code: its widget, icon, allowed sizes and settings. "Trackpad", "Action button". |
| **Block** | One module placed on a page, with its own size and settings. |
| **Page** | A named, ordered list of sections; one tab in the bar. |
| **Section** | A horizontal band of a page: either a grid of small blocks, or one block that stretches to fill height. |
| **Layout** | A named set of pages, in order, with a theme. A user can have several; one is the default. |
| **Template** | A layout or a single page saved as JSON, bundled with the app or imported. |
| **Theme** | Colours (and font choice) for the app; set per layout, with optional per-page and per-button accents. |

## Layout model

A free-form canvas is hard to edit with a thumb and breaks across phone sizes.
Instead a page is a **vertical stack of sections**:

- **Grid section** — a 4-column grid. Each block spans 1–4 columns and 1–2
  rows. Good for buttons, toggles, status cards.
- **Fill section** — one block that takes a share (`flex`) of the height left
  after grid sections. Good for the trackpad and the lists. A page can have
  several (e.g. history list `flex: 1` above a trackpad `flex: 2`).

That reproduces each current screen (Remote = key bar grid + trackpad fill +
mouse buttons grid) and is simple to lay out with `Column`/`Expanded` and a
small custom grid — no new packages. A page with no fill section scrolls.

## Module catalogue (v1)

Each comes out of an existing screen; the extraction is step 1 below.

| Module | From | Settings |
|---|---|---|
| Trackpad | `remote_screen.dart` `_Trackpad` | sensitivity, show grid trail |
| Mouse buttons | `_MouseButton` | which buttons (L/R/both) |
| Key bar | `_KeyBar` | which modifiers and special keys |
| Live keyboard | the offscreen `TextField` + toggle in `RemoteScreen` | — |
| Send clipboard | `ClipboardScreen._sendClipboard` (text and images) | label |
| Get computer clipboard | `ClipboardScreen._fetchFromComputer` | — |
| Compose & send | the text field on the clipboard screen | — |
| History list | `_HistoryList`, `_ClipTile` + search | show search, max items |
| Library list | `LibraryScreen` list + category chips | category filter, kinds, show search |
| **Action button** | new; runs through `LibraryController.run` / `MacroRunner` | see below |
| Dongle status | `widgets/status_card.dart` | compact / full |
| Page link | an action button with `OpenPage` | target page |
| Media keys | new; needs firmware support (see *Media keys*) | which keys: play/pause, next, previous, volume up/down, mute |

### Action button — the "tool button"

The heart of "make your own app". One block = one tap target, with a label,
icon, colour and an action:

```dart
sealed class ButtonAction {}
class RunLibraryItem extends ButtonAction { final int itemId; }       // text, shortcut or macro
class RunSteps       extends ButtonAction { final List<MacroStep> steps; } // inline, not in the library
class SendClipboard  extends ButtonAction {}
class FetchClipboard extends ButtonAction {}
class OpenPage       extends ButtonAction { final String pageId; }
class MediaKey       extends ButtonAction { final MediaUsage key; }   // needs firmware support
```

`RunSteps` reuses `MacroStep` and its JSON, so the macro editor and key picker
(`library_editor.dart`, `widgets/key_picker.dart`) are reused for editing.
A `RunLibraryItem` whose item was deleted shows as "missing" rather than
breaking the page; one in a **sensitive** category asks for Face ID first via
the existing unlock controller and never shows its text on the button.

## Progress

- **Step 1 (done)**: the screens' parts are standalone blocks in
  `app/lib/workspace/modules/`; state they shared lives in providers.
- **Step 2 (done)**: `model.dart` (layout, page, section, block, settings,
  theme spec), `button_action.dart`, `icons.dart`, `module_registry.dart`
  (19 modules), `layout_check.dart`, and `assets/templates/classic.json`.
  Notes for step 4: a one-column `square` block is drawn square at cell
  height and the row's other blocks share the rest (so Classic's send row
  matches today's); natural-height blocks are full width; the keyboard
  toggle is 44 pt and should be centred in its 54 pt cell; only the visible
  page may hold the live-keyboard focus.

- **Step 3 (done)**: `CbTheme.build(ThemeSpec, Brightness)` with five
  presets in `app/lib/theme/theme_presets.dart` (Pixel Indigo — today's look,
  unchanged — Terminal, Amber, Paper, High Contrast) plus a custom seed
  colour; headings read the theme's font (`CbType.heading`), pixel or bold
  mono. The app's theme comes from `appThemeProvider` (default for now).
  Every preset passes WCAG AA on the surfaces the app uses (`theme_test.dart`).

  ![The presets](../images/theme-presets.png)

- **Step 4 (done, behind a flag)**: `block_page.dart` draws a page from its
  spec (header actions, grid rows with square one-column cells, fill
  sections, docked sections pinned to the bottom, unsupported blocks, a
  scrolling page when nothing fills); `workspace_shell.dart` builds the tabs
  from the active layout (MORE beyond five pages) and drops the live keyboard
  on page switch. Run it with `flutter run --dart-define=CB_BLOCK_SHELL=true`.
  The shell tests run against both shells and pass; side-by-side screenshots
  of Classic differ only by a few points of vertical spacing.

- **Step 5 (done)**: schema 4 adds `layouts` and `dongle_layouts`;
  `LayoutRepository` keeps exactly one default and drops a deleted layout's
  assignments; `LayoutController` seeds Classic on first run (so upgrades look
  the same) and `activeLayoutProvider` follows the targeted dongle. The new
  shell is the only shell: `app_shell.dart` and the three fixed screens are
  gone, and the build flag with them. A layout that can't be read or has no
  pages shows a "reset to Classic" screen; nothing is overwritten otherwise.

- **Step 6 (done)**: the `action_button` module ("Tool button",
  `modules/action_button.dart`): runs a library item or its own steps, sends
  or gets the clipboard, opens compose, or opens a page; icon-only at one
  column, tall at two rows; any of the five theme roles, solid or outlined.
  A sensitive item asks for Face ID and its name never shows (button or
  notice) unless the user labels it; deleted items and pages show as missing.
  `editActionButton` opens its settings sheet, reusing the library's
  `MacroStepsEditor`. Page accents (`role_colors.dart`) recolour a page.
  Sensitive categories now re-lock from the shell, not the library list.
  Terminal and Amber gained matching secondary/tertiary/error colours; every
  button colour passes AA in every preset.

  ![Tool buttons and their settings](../images/tool-buttons.png)

- **Step 7 (done)**: edit mode. Hold a page's tab (or use "edit this page"
  in a help sheet) to edit it: blocks get frames and open a menu (settings,
  width, height, move earlier/later, remove); sections get a bar (move up/down,
  dock, height share, remove); "+" buttons add header buttons, blocks to a
  section, or new sections via a grouped picker. A toolbar above the tabs has
  undo, page settings (names, header, background, accent, icon, move,
  duplicate, delete) and add page. Edits are pure functions
  (`layout_edits.dart`) applied through `LayoutController.edit`, which saves
  at once and keeps a 50-step undo per layout for the session. Settings
  sheets exist for the tool button, key bar, notice, library list and help.
  Blocks move with arrows rather than drag and drop for now.

  ![Edit mode](../images/edit-mode.png)

- **Step 8 (done)**: a LAYOUTS screen (from the dongle list's header):
  each layout with its theme swatches, pages, default status and the dongles
  using it; new (from Classic, blank or a copy), rename, duplicate, make
  default, delete (not the default; its dongles go back to the default),
  theme, and "use on" the connected dongle. A paired dongle's ⋯ menu picks its
  layout (or makes one), and the row shows it. The theme picker (also on the
  edit toolbar) has live preset cards, 12 custom colours, light/dark/phone
  (off for one-brightness presets) and pixel/mono headings; changes apply at
  once and undo like any edit. The edit toolbar lost its "EDITING" label to
  fit a 320 pt phone.

  ![Layouts and themes](../images/layouts-and-themes.png)

- **Step 9 (done)**: four more templates in `assets/templates/` —
  Clipboard only, Presenter (previous/next, play for Keynote ⌥⌘P and
  PowerPoint ⌘⇧↵, black screen, end, pointer), Developer (Terminal theme;
  Terminal, switch app and edit shortcuts, key bar, history, plus REMOTE and
  CLIPBOARD) and Trackpad (headerless). New layouts start from any template;
  edit mode adds a page from one. Layouts and pages copy out as text
  (`layout_io.dart`; warns if buttons type text) and import from the
  clipboard or a file, after a review listing what each steps button
  presses. Imports get fresh ids (page links kept) and library-item buttons
  are reset, since item numbers belong to the other phone. One-column blocks
  now line up as quarter columns; squares only in rows mixing them with
  wider blocks. Templates load through `templateLoaderProvider`.

  ![Templates and the import review](../images/templates.png)

- **Step 11 (done)**: `accessibility_test.dart` runs Flutter's iOS tap-target
  (44 pt), labelled-target and text-contrast guidelines over every page of
  every template, Classic in each preset, edit mode and every editing sheet
  and screen, and lays every template out at 1.35× text. It found the edit
  toolbar's compact 40 pt buttons; they're 48 pt again, with tighter padding
  so it still fits 320 pt. A "Your pages" help topic (linked from page
  settings, and choosable for help buttons), dongle-screen help about
  layouts, and the user docs (getting-started "Make it yours", README,
  architecture limitations) are updated.

**Left to do**

- **Step 10, media keys in the app**: waiting on the firmware PR
  (HaydenKaufmann/clipbridge#17). Then a Media keys module, a `MediaKey`
  button action, and a Media template.
- Smaller things noticed along the way: drag and drop for blocks; editing a
  layout that isn't on screen; a share sheet for exports (needs a package);
  the key bar's edit badge sits half off-screen; the trackpad gets small on
  REMOTE in edit mode.

## Code structure

```
lib/workspace/
  model.dart            Layout, PageSpec, Section, BlockSpec, ButtonAction, ThemeSpec (+ JSON)
  themes.dart           built-in themes; ThemeSpec → ThemeData (replaces the fixed seed in cb_theme.dart)
  module_registry.dart  ModuleSpec { id, name, icon, sizes, defaultConfig, settingsBuilder, builder }
  modules/              one file per module, wrapping the extracted widgets
  templates.dart        loads bundled templates (assets/templates/*.json)
  workspace_repository.dart  load / save in the database
lib/state/layout_controller.dart      all layouts, the active one, dongle assignments, edits, undo
lib/screens/page_view.dart           renders one PageSpec
lib/screens/workspace_shell.dart     replaces app_shell.dart: tab bar from pages
lib/screens/edit/                    edit mode, block picker, block settings, page settings
```

Blocks get their settings as an immutable map validated by the module, so a
template from a newer app version with unknown modules or settings loads with
those blocks shown as "unsupported" instead of failing.

## Storage

Schema v4 of `AppDatabase` adds two tables. Each layout is one versioned JSON
document; a second table says which layout each dongle uses.

```sql
CREATE TABLE layouts(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  is_default INTEGER NOT NULL DEFAULT 0,   -- exactly one row is 1
  format INTEGER NOT NULL,                 -- JSON format version, migrated in Dart
  doc TEXT NOT NULL,                       -- pages, sections, blocks, theme
  updated_at INTEGER NOT NULL
);
CREATE TABLE dongle_layouts(
  dongle_id TEXT PRIMARY KEY,              -- KnownDongle.id
  layout_id INTEGER NOT NULL REFERENCES layouts(id) ON DELETE CASCADE
);
```

A layout is one document (rather than pages/blocks tables) because the same
JSON is the template and export format, undo is a matter of keeping the
previous document, and the data is tiny. It lives in the encrypted database
since inline `RunSteps` can contain typed text. On first launch after the
upgrade there are no rows, so the app creates a "Classic" layout from the
template and makes it the default.

## Layouts per dongle

- There is always one **default** layout. A dongle with no assignment uses it,
  so a user who never touches this has one layout, as now.
- On the dongle list (and in a dongle's settings) the user picks a layout for
  that dongle: the default, an existing one, or "new from template". Deleting
  a layout moves its dongles back to the default (the cascade drops the rows);
  the default can't be deleted, only replaced by marking another as default.
- When the connected dongle changes (`dongleProvider`), `LayoutController`
  switches to that dongle's layout and opens its first page. With no dongle
  connected (browsing the library, say) the last layout used stays.
- Layouts are managed from a LAYOUTS screen: rename, duplicate, set default,
  delete, export, and the list of dongles using each.

## Themes

- `cb_theme.dart` today builds everything from one fixed indigo seed. It
  becomes a function of a `ThemeSpec`: seed or full palette, light/dark/system,
  heading font (pixel Silkscreen or the plain mono), and background (cell grid
  on/off). The current look is the built-in **Pixel Indigo** theme and the
  default, so nothing changes until a user picks something else.
- Built-in themes to start: Pixel Indigo, Terminal (green on black), Paper
  (light, plain mono headings), Amber, High Contrast. Plus "Custom": pick a seed
  colour and the rest is generated with `ColorScheme.fromSeed`, so contrast
  stays sane.
- The theme belongs to the **layout**, so a work dongle and a home dongle can
  look different at a glance. A **page** can override the accent colour, and
  an **action button** can have its own colour — chosen from the theme's
  palette roles (primary, secondary, tertiary, error, neutral) rather than
  free hex, so buttons stay readable when the theme or light/dark changes.
- Themes are part of the layout JSON, so they travel with templates and
  exports. Existing hard-coded colours (`CbColors`, glows) are checked so they
  read from the scheme, not from constants.

## Media keys

Play/pause, next/previous track, volume up/down and mute are USB HID
**consumer control** usages, which the dongle can't send yet: its HID
interface (`firmware/main/usb_keyboard.c`) declares a keyboard report and a
mouse report only. Adding them:

1. **Firmware**: add `TUD_HID_REPORT_DESC_CONSUMER` with a new
   `REPORT_ID_CONSUMER` to the report descriptor, an `EV_CONSUMER` event that
   presses then releases a 16-bit usage, and a new op in the input batch
   (`cb_protocol.h`). Changing the descriptor makes the computer re-enumerate
   the device once after the update.
2. **Capability**: the dongle reports media-key support through the version
   handshake, the same way `canReadClipboard` gates "get computer clipboard".
   On older firmware media buttons show disabled with "update the dongle's
   firmware" (the in-app OTA can do that).
3. **App**: `InputBatch.consumer(usage)`, a `MediaKeyStep` in `MacroStep` (so
   macros can use them too, and DuckyScript import/export maps its
   `MEDIA_*` keys), the Media keys module and the `MediaKey` button action.

This is independent of the frontend work and can land first, on its own
branch; the module and button action are added once both are in.

## Home screen (replaces the tab bar)

Since November 2026 the app opens on an iPhone-style home screen instead of a
tab bar (`app/lib/home/`):

- **Grid.** Pages of 4 × 6 cells, swiped between, with page dots. A layout's
  `home` holds the pages, each an ordered list of tiles; `HomeGrid.pack`
  places them first-fit, left to right and top to bottom, so moving one tile
  reflows the rest. What doesn't fit moves to the front of the next page.
- **Tiles.** A 1×1 tile is an app's icon (tap opens the app). Bigger tiles
  are the app's widgets, used in place: 2×1, 3×1, 4×1, 2×2, 4×2 and 4×4.
  Each widget lists the sizes it comes in.
- **Apps.** Built in: Remote, Clipboard and Library (pages of blocks; Clipboard holds the history) and
  the system apps Store, Settings, Dongles and Computer Setup. Store
  extensions add more (see `docs/extensions.md`), and the user can make their
  own app: a page of blocks, blank or copied from another app.
- **System page.** Left of the first page is a fixed page holding the system
  apps (`systemPageApps`), in the same grid. It's always there and can't be
  edited: tap to open, nothing to hold or drag. The system apps only live
  there, so they never go on the editable pages; the app opens on page 1, and
  the page dots show the system page as a hollow square.
- **Standard home.** Page 1 is the Remote trackpad (4×4, with the keyboard
  between its mouse buttons) over the Clipboard buttons (4×2); page 2 is Ask
  AI (4×2) over the Library (4×4).
- **Keyboard widget** (Remote, 2×1 to 4×1). Tapping it types live on
  the computer from the home screen itself: home holds a hidden keyboard
  field while it's in front (an open app holds its own, so they never both
  do), the keyboard covers the bottom of the grid rather than squashing it,
  and the key bar rides above the keyboard with a button to hide it. Without
  a dongle it opens Dongles. (A separate Keyboard app existed briefly; its
  icons turn into this widget, at the widest size that fits in place.)
- **New built-in apps.** A layout's `seenApps` lists the built-in apps it has
  been offered. On load, any built-in app not in it gets its icon added once;
  removing it after that sticks.
- **App pages.** An app's page is the user's copy in `layout.pages` (same id
  as the app) if there is one, else its default. The copy is made on the
  first edit; "Reset page" deletes it.
- **Dongle bar.** A thin strip at the top of the home screen and of apps:
  the dongle in use and its state. Tap to switch dongles (or open Dongles).
- **Opening apps.** An app grows out of its tile (`AppRoute`) and goes back
  with the HOME tab at the bottom (tap or swipe up) or the system back
  gesture.
- **Wiggle mode.** Hold an empty spot (or a tile, then drag) to move tiles;
  the others make room live. Drag to a side edge to carry a tile to the next
  page. "−" removes a tile from Home (undo in the notice), tap a tile for its
  sizes and widgets, "+" adds apps and widgets or makes a new app.
- **Edit mode** (a page's blocks) is as before, opened from a tile's menu
  ("Edit this app's page") or a page's help sheet.

Layouts in format 1 (tabs) aren't migrated: they start afresh from the
standard home screen, keeping their name and theme. An imported format 1
layout gets an icon for each of its pages.

## Templates

`assets/templates/home.json` is the standard home screen every install
starts from. The old page templates (Presenter, Developer and so on) moved to
the store as extensions.

## Steps

Each step leaves the app working and the tests passing.

1. **Extract** the trackpad, mouse buttons, key bar, live keyboard, history
   list, library list, send/fetch logic and compose field out of the three
   screens into standalone widgets in `lib/workspace/modules/`. The old
   screens are rebuilt from them. No visible change.
2. **Model + registry**: the types above (including `ThemeSpec`), JSON in and
   out, module registry, and the Classic template as JSON. Unit tests for
   round-tripping and for unknown modules/settings.
3. **Themes**: `cb_theme.dart` driven by a `ThemeSpec`, Pixel Indigo as the
   default reproducing today's look exactly, hard-coded colours moved onto the
   scheme. No visible change yet.
4. **Renderer**: `PageView` and `WorkspaceShell` draw the Classic template
   from the model, behind a debug flag; compare against the old shell
   (golden or widget tests; `app_shell_test.dart` is the starting point).
5. **Storage**: database v4 (`layouts`, `dongle_layouts`),
   `WorkspaceRepository`, `LayoutController` with one default layout; make the
   new shell the default and delete `app_shell.dart`.
6. **Action button**: the module, its settings sheet reusing the macro/key
   editors, sensitive-item unlock, missing-item state, button colours.
7. **Edit mode**: add/remove/move/configure blocks, add/rename/reorder pages,
   page accent, undo.
8. **Layouts & themes UI**: the LAYOUTS screen, assigning a layout to a dongle
   from the dongle list, switching on connect, the theme picker and custom
   seed colour.
9. **Templates**: the gallery, the extra templates, import/export.
10. **Media keys in the app**: module, button action and `MediaKeyStep`, once
    the firmware side (see *Media keys*) has landed.
11. **Finish**: accessibility labels for user-made blocks, contrast check of
    every built-in theme, walkthrough and help text, docs (`architecture.md`,
    `getting-started.md`).

Steps 1–5 are the foundation and are mostly refactoring; 6–10 are the
user-facing features and can each be one PR. The firmware half of media keys
runs in parallel on its own branch.

## Decided

- **Several layouts with a default**, assignable per dongle (see *Layouts per dongle*).
- **Themes**: per layout, with page and button accents (see *Themes*).
- **Media keys**: yes, as a firmware + app change (see *Media keys*).

## Open questions

- **iPad / landscape**: the 4-column grid could become 8 columns on wide
  screens; not in v1.
- **Sharing layouts between phones**: export/import JSON covers it for now;
  no sync.
