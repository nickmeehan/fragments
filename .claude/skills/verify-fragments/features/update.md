# Update

When a newer release exists, the menu-bar menu offers it and the panel shows it: the new version, the version you
have, and what changed in each release since, newest first. `↩` installs it and relaunches. A failed install says why
in the footer, and `↩` tries again.

## Sub-features

- `update`: `Fragments 0.6.0`, `You have 0.1.0`, and the notes for 0.6.0, 0.5.0 and 0.4.0.
- `update-installing`: the footer reads `installing 0.6.0…`.
- `update-failed`: the footer reads `Couldn't install 0.6.0: The network connection was lost. ↩ tries again.`

## How to get to it (user POV)

- Choose `Update to <version>…` at the top of the menu-bar menu. `menu-update` in
  [Menu and Settings](./menu-and-settings.md) shows it.
- A notification announces each new version once.
- In the panel: `↩` installs and relaunches, `esc` closes.

## Driving it with CI

Preconditions:

- Doctor passes, and `tmp/renders` holds the run's download.
- The releases come from `fixtures/releases.json`, not GitHub. The version you have is the Debug build's.

- **Update.** The tour shows the update. Open `head/update.png`. It shows the app icon, `Fragments 0.6.0`,
  `You have 0.1.0`, a bulleted list under each release, and the footer `↩ install and relaunch · esc close`.
- **Installing.** The tour presses `↩` (`update-installing`). Nothing downloads: the tour only draws the state.
- **Failed.** The tour reports a lost connection (`update-failed`).
- **Find them.** Run `jq -r '.screens[] | select(.name | startswith("update")) | "\(.answer) \(.name)"'
  tmp/renders/renders.json`. In `variants.md` the view is `UpdateView`.
- **Regression.** A release missing or out of order, a note that still shows its `feat:` prefix, author or link, or a
  footer that doesn't match the state.

## Gotchas

- The notes are the `feat`, `fix` and `perf` lines of the release bodies in `fixtures/releases.json`. Editing that file
  changes `update`, and that is expected.
- Downloading, installing and relaunching are never drawn. Report them as unverified.
