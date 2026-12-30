# Actions

`⌘,` in the list opens the actions. The dictation tools come first: the one that's on starts as a fragment opens.
The actions a fragment can be sent to come next. Each row says whether it's bundled or yours, then shows its chord and
whether it's on, or a problem such as `didn't compile`. `↩` opens an action's settings, or its problem.

## Sub-features

- `actions`: Wispr Flow (on) and Murmur (off) under Dictation, then Cowork, Rex, `broken` (`didn't compile`) and
  Remind (`⌘R`) under Actions.
- `actions-recording`: `r` records a new chord for the selected action.
- `actions-recording-taken`: the chord pressed is macOS's, `⌘Q is macOS's. Press another.`
- `actions-chord-problem`: Remind on a bare `r`, `R needs ⌘: without it the key types into the editor.`
- `actions-recording-unbound`: recording again from that problem.
- `actions-tool-off`: Murmur, a dictation tool that's off, selected.
- `actions-broken`: `broken` selected.
- `actions-compiling`: an action while it compiles.
- `actions-empty`: no actions at all.
- `action-<id>`: each action's page, one per action: `wisprflow`, `murmur`, `cowork`, `rex`, `remind`, and `broken`,
  whose page shows the compiler's error.
- `action-remind-set`: Remind after its `When` and `Notify when done` settings change.
- `action-remind-editing`: Remind's `Note` field being edited.
- `action-remind-gone`, `action-broken-gone`: an open page whose action disappears.

## How to get to it (user POV)

- In the list, press `⌘,`. The Settings window's Dictation section points here too.
- In the actions: `j/k` move, `space` turns one on or off, `r` rebinds its chord, `↩` opens its settings, `o` opens its
  folder, `esc` goes back.
- On an action's page: `j/k` move, `↩` edits a setting, `esc` goes back to the actions.

## Driving it with CI

Preconditions:

- Doctor passes, and `tmp/renders` holds the run's download.
- The actions are bundled (`FragmentsCore/Actions`, `FragmentsCore/Dictation`) or come from `fixtures/actions` and
  `fixtures/dictation`. They compile on the CI Mac. `broken` is meant to fail.

- **Actions.** The tour presses `⌘,` in the list. Open `head/actions.png`. It shows the six rows above, Wispr Flow
  selected, and the footer `j/k move · space off · ↩ settings · o open folder · esc back`.
- **Each page.** The tour presses `↩` on every action in turn, which draws each `action-<id>`. `head/action-remind.png`
  shows `List`, `Folder`, `When`, `Notify when done`, `Note` and `Sound`. `head/action-broken.png` shows `It didn't
  compile:` and the error from `Broken.swift`.
- **Chords.** The tour presses `r` (`actions-recording`), then `⌘Q` on Remind (`actions-recording-taken`). It sets
  Remind's chord to a bare `r` (`actions-chord-problem`) and presses `r` again (`actions-recording-unbound`).
- **States.** The tour selects Murmur and `broken`, then marks `broken` as compiling, then empties the list.
- **Settings.** On Remind's page the tour changes `When` and `Notify when done`, edits `Note`, then removes Remind and
  `broken` while their pages are open.
- **Find them.** Run `jq -r '.screens[] | select(.name | test("^action")) | "\(.answer) \(.name)"'
  tmp/renders/renders.json`. In `variants.md` the views are `ActionsView`, `Heading`, `ActionSettingsView`,
  `ActionProblemView` and `LineRow`.
- **Regression.** An action other than `broken` shows `didn't compile`. A row's `Bundled` or `Yours`, chord or `on`
  changed when no action did. A problem line is cut off or overlaps the name.

## Gotchas

- Screen names follow action ids. Renaming an id reads as one `removed` screen and one `net new`.
- Adding an action adds an `action-<id>` screen, and changes `actions`, `capture` and `kickoffs` as well.
- `action-broken` draws the CI Mac's compiler error. `bin/renders` copies the fixtures to one path so that the text
  matches between head and base.
- Choices stay in memory in the tour, so nothing it turns on or off is saved.
- What an action does when it runs has no picture. The UI tests cover `⌘,` and starting an action
  (`FragmentsUITests/CaptureFlowTests.swift`).
