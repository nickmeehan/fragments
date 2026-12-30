# Capture panel

A hotkey opens the capture panel with the draft in focus. The footer names what the draft can become: `⌘↩ keep` saves it
as a note, each action's chord sends it to that action, `⌘K all` lists every action to send it with, and `esc discard`
throws it away.

## Sub-features

- `capture`: a draft, with the caret at its end and a hint for each action that's on.
- `capture-empty`: the panel opened without dictation: only the caret and the same footer.
- `kickoffs`: `⌘K` lists every action that has a chord under `Send with…`, with the first one selected.
- `kickoffs-filtered`: typing filters the list, and the typed letters are bold in each name.
- `kickoffs-no-match`: a filter that matches no action, `Nothing on matches “zz”.`

## How to get to it (user POV)

- Press `option+space` for a new fragment with dictation, or `control+option+space` without. Settings can change both.
- Choose `New Fragment` or `New Fragment Without Dictation` from the menu-bar menu.
- In the panel, press `⌘K` for the list of actions. Type to filter it, and press `esc` to go back to the draft.

## Driving it with CI

Preconditions:

- Doctor passes, and `tmp/renders` holds the run's download.
- The actions are the bundled ones and those in `fixtures/actions`: Cowork, Rex, Remind, and `broken`, which never
  compiles.

- **Draft.** The tour opens the panel with `Snapshot.sampleText`. Open `head/capture.png`. It shows `Remind me to send
  the Q4 invoice to Arbor on Monday…` with the caret after `slow.`, and the footer `⌘↩ keep · ⌘⌥↩ Cowork · ⌘⇧↩ Rex ·
  ⌘R Remind · ⌘K all · esc discard`.
- **List of actions.** The tour presses `⌘K`. Open `head/kickoffs.png`. It shows `Send with…`, then Cowork (selected),
  Rex and Remind, each with its chord on the right.
- **Filter.** The tour types `co`. Open `head/kickoffs-filtered.png`. Only Cowork is left, with `Co` in bold.
- **Empty and no match.** Near the end, the tour opens the panel without dictation (`capture-empty`), presses `⌘K` and
  types `zz` (`kickoffs-no-match`).
- **Find them.** Run `jq -r '.screens[] | select(.name | test("^(capture|kickoffs)")) | "\(.answer) \(.name)"'
  tmp/renders/renders.json`. In `variants.md` the views are `CaptureView`, `KickoffsView`, `FilterField` and `LineRow`.
- **Regression.** A hint, an action or a chord is missing, renamed or out of order, and no action changed. The bold
  match is gone from `kickoffs-filtered`. The draft or the caret moved.

## Gotchas

- Dictation is off in the tour, so no picture shows it running.
- What a send does happens outside the panel: a note file, a Rex session, a Cowork task. No picture shows it. The UI
  tests cover keep, `⌘K` and the hotkeys (`FragmentsUITests/CaptureFlowTests.swift`).
- The hints come from the actions that are on, and the list from those that also have a chord. Adding, renaming or
  turning off an action changes `capture`, `kickoffs` and the actions screens together. That is expected, not a
  regression.
- `bin/renders` keeps the caret from blinking, so the caret is always in the picture.
