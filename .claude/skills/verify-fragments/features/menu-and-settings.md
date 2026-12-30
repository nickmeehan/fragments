# Menu and Settings

Fragments lives in the menu bar. Its menu opens a new fragment, with or without dictation, the list, Settings, and
Quit, and offers an update when there is one. The Settings window holds the fragments folder, the three hotkeys, a
pointer to the dictation tools, and the usage toggle.

## Sub-features

- `menu`: `New Fragment`, `New Fragment Without Dictation`, `Fragments…`, `Settings…` and `Quit Fragments`.
- `menu-update`: the same, under `Update to 0.6.0…`.
- `settings`: `Fragments Settings`, with `Folder`, the three hotkeys, `Dictation`, and `Share anonymous usage`.

## How to get to it (user POV)

- Click the Fragments glyph in the menu bar.
- Choose `Settings…` from that menu.

## Driving it with CI

Preconditions:

- Doctor passes, and `tmp/renders` holds the run's download.
- Settings shows the defaults: the tour never types into it.

- **Menu.** The tour hides the panel, points the app at an empty list of releases, and clicks the menu-bar item
  (`menu`).
- **Menu with an update.** The tour points the app back at `fixtures/releases.json` and clicks again. Open
  `head/menu-update.png`. It shows `Update to 0.6.0…`, a divider, the three fragment items, `Settings…` and
  `Quit Fragments`.
- **Settings.** The tour chooses `Settings…` from that menu. Open `head/settings.png`. It shows `Folder` `~/.fragments`,
  the hotkeys `option+space`, `control+option+space` and `option+shift+space`, the Dictation note, and the usage toggle
  on, with links to the privacy policy and the source code.
- **Find them.** Run `jq -r '.screens[] | select(.name | test("^(menu|settings)")) | "\(.answer) \(.name)"'
  tmp/renders/renders.json`. In `variants.md` the views are `UpdateItem` and `SettingsView`.
- **Regression.** A menu item missing, renamed or moved. A default hotkey or folder changed. The usage toggle off by
  default. The Settings window cut off at the bottom.

## Gotchas

- The pictures hold only the menu and the window, never the menu bar.
- The tour finds Settings by a menu item whose title starts with `Settings`. Renaming it stops the tour, and
  `renders.json`'s `error` says `no Settings… item in the menu`.
- What happens when a hotkey, the folder or the toggle changes has no picture.
