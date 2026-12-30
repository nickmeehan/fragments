# Fragments list

The list shows every fragment, newest first. Each row has a `⌘1`–`⌘9` badge, an icon for where it went (a note, Rex,
Cowork), its title or text, and on the right either its age or its session's state. A blocked session shows what it
waits for with an orange dot. A working one shows a green dot, with any words its agent reported.

## Sub-features

- `list`: the five fixture fragments, with a blocked Rex session (`approve Bash: git push`) and a working one.
- `list-title`: `⌘T` edits the title of the selected row.
- `list-filter`: typing `list` keeps the rows whose title or text matches.
- `list-no-match`: a filter that matches no fragment.
- `list-empty`: no fragments at all.
- `list-long`: more rows than fit, scrolled to the last one.
- `list-working-words`: the working session with the words its agent reported, `Reading the settings keys`.
- `detail`: `↩` opens a fragment's text to edit, and `esc` saves it and goes back.

## How to get to it (user POV)

- Press `option+shift+space`, or choose `Fragments…` from the menu-bar menu.
- In the list: `↑↓` move, `↩` open, `⌘1`–`⌘9` jump, `⌘T` title, `⌘N` new, `⌘D` trash, `⌘,` actions, `esc` close.
  Typing filters.

## Driving it with CI

Preconditions:

- Doctor passes, and `tmp/renders` holds the run's download.
- The fragments are `fixtures/*.md`. The `fixtures/rex` stub, not Rex, reports the session states.

- **List.** The tour opens the list. Open `head/list.png`. It shows five rows, `buy stamps on the way home` first and
  selected, with `⌘1` to `⌘5`. `List flicker on trash` shows `approve Bash: git push` and an orange dot.
  `Rename the old settings keys` shows a green dot. The other rows show `2 years ago`.
- **Title.** The tour presses `⌘T` (`list-title`).
- **Detail.** The tour opens the first row. Open `head/detail.png`. It shows `buy stamps on the way home` with the
  caret, and the footer `esc back (saves)`.
- **Filter.** The tour types `list` (`list-filter`), then later `zz` (`list-no-match`).
- **Other states.** The tour moves every fragment aside (`list-empty`). It adds eight older ones and moves to the last
  row, taking `list-long` 3 seconds later so the scroll settles. Last, it gives the working session words
  (`list-working-words`).
- **Find them.** Run `jq -r '.screens[] | select(.name | test("^(list|detail)")) | "\(.answer) \(.name)"'
  tmp/renders/renders.json`. In `variants.md` the views are `ListView`, `Row`, `Dot`, `DetailView` and `Editor`.
- **Regression.** Rows out of order, a badge, icon or dot missing, a dot off its row's right edge, or long text that
  runs into the right column instead of ending in `…`.

## Gotchas

- Ages are counted from the CI Mac's clock. A PR's base pictures can be kept from an earlier day. When a fixture's age
  ticks over between the two, as `2 years ago` becoming `3 years ago`, list screens answer `changed`, with the
  `difference` box on the right column, though no code changed.
- What `⌘N`, `⌘D` and opening a Rex session do has no picture. The UI tests cover jumps, filtering, titling and Rex
  (`FragmentsUITests/CaptureFlowTests.swift`).
