# Renders

`bin/renders` has the app draw every screen it has, from the fragments and actions in `fixtures/`, and checks two
things about the pictures:

- **Nothing was left out.** Every branch of view code ran while some picture was being drawn. A branch no picture
  drew fails the run, named by file and line.
- **What changed.** On a PR each picture is held against the same screen drawn from the base branch, and gets
  exactly one answer: no change, changed, net new or removed.

The first is what makes the second worth reading. "No screen changed" means little while a screen, or a state of
one, has no picture to compare.

It runs in CI, on every PR and on `main`, not on your Mac: the app takes over the screen while it draws.

## The flow

<!-- flow: `ruby renders/flow.rb --write` draws this from .github/workflows/ci.yml and bin/renders -->
```mermaid
flowchart TD
  subgraph renders ["renders job"]
    direction TB
    subgraph renders_0 ["Draw every screen and check the pictures"]
      direction TB
      renders_0_0["Build this branch and tour it: a picture of every screen, and what had run by each"]
      renders_0_1["Read each picture's counters"]
      renders_0_2["Build the base and tour it from the same fixtures"]
      renders_0_3["Give every screen its answer, match every branch of view code to a picture, write the report"]
      renders_0_4["Pass only if the tour finished and every branch has a picture"]
      renders_0_0 --> renders_0_1 --> renders_0_2 --> renders_0_3 --> renders_0_4
    end
    renders_1["Keep the pictures, the answers and the variant map"]
    renders_2["Show the variant map on the run's page"]
    renders_3["Name every screen under its answer in a PR comment"]
    renders_0 --> renders_1 --> renders_2 --> renders_3
  end
  subgraph report ["report job"]
    direction TB
    report_0["Fetch the report and its pictures"]
    report_1["Publish the report on the PR as a pull request artifact"]
    report_0 --> report_1
  end
  renders --> report
```
<!-- /flow -->

The diagram is drawn from what runs: the named steps of the `renders` and `report` jobs, and the stages `bin/renders`
announces. A test fails when it's out of date; `ruby renders/flow.rb --write` redraws it.

## The tour

`Fragments.app --snapshot DIR` is the app's own walk through itself (`Fragments/Snapshot.swift`). It drives the panel
the way keys do, through `AppModel`, images its own windows into `DIR` and quits. First each screen as you'd first
meet it, then the variants: a list nothing matches, an empty one, a chord that's taken, an install that failed. Last,
what's outside the panel: the menu bar item's menu, with and without an update, and the Settings window.

The tour is made of steps, and a picture answers for one step:

1. A step changes what the app shows: a key, a filter, a fixture moved aside.
2. Before the next step runs, the app is given a moment to draw the last one and the counters are saved as a
   checkpoint.
3. A picture saves the counters again. Whatever ran since the copy before it ran to draw that picture.

Without the checkpoints a view the tour changes and then leaves would count for the screen that replaced it, because
SwiftUI evaluates a view once more on its way out.

Both renders of a PR, its own and the base's, draw from the PR's `fixtures/`. A fixture you change shows in both, so
it never reads as a change to a screen.

## The coverage gate

The renders build of the app counts every region of code that runs (llvm's coverage): a function's body, each branch
of an `if` or a `switch`, each side of a `?:`, the right of a `??`, each closure. `renders/coverage.rb` reads the
counters saved at each picture and asks of every region of view code which pictures drew it.

- **View code** is every file under `Fragments/` with a SwiftUI `body` in it.
- **Handlers don't count.** Code that returns nothing draws nothing: it runs on a key or a click, and the UI tests
  are what press those.
- **Neither does what can't differ**: the condition of an `if`, the subject of a `switch`, the code after a block
  that can't leave.
- **A scene's body** runs once, as the app launches, and that is all that's asked of it. A branch that ran only at
  launch is a gap: the tour has to reach it again, in front of a picture.

A gap is a region no picture drew. The run fails and says where, and why:

```
Fragments/PanelViews.swift:90: `if model.shown.isEmpty {` never ran
```

To close one, add a step to the tour that reaches the branch and a picture of what that step drew; if the branch
needs data the fixtures lack, add it to `fixtures/`. If no screen can reach it, the branch is dead code: delete it.

What the gate can and can't say:

- It says a branch ran while a picture was being drawn. It doesn't say the picture looks right, or that the branch's
  pixels are inside the window's frame.
- It errs towards failing. A branch drawn at a checkpoint and not again for the picture is reported as one that
  "ran only on the way between two pictures".
- A change that adds no branch (a colour, a font, a string) adds nothing to cover. The pixel compare is what sees it.

## The four answers

`renders/screens.rb` holds each picture against the base's picture of the same name. Two pictures are the same when
no pixel is more than 2 of 255 apart in any channel: an overlay scroll bar fades on its own clock, a real change moves
far more.

| Answer | Means | The report shows |
| --- | --- | --- |
| no change | the base drew the same picture | the picture |
| changed | the base drew a different one | before and after, and where they differ |
| net new | the base has no picture of that name | the PR's picture |
| removed | the PR has no picture of that name | the base's picture |

Where they go:

- `tmp/renders/renders.json`: every screen with its answer and its pictures' paths, every gap, every variant.
- `tmp/renders/summary.md`: the names under each answer. CI posts it as the PR's comment.
- `tmp/renders/report/`: `report.md` and the pictures it shows. CI's `report` job publishes it on the PR as a pull
  request artifact named `renders`, tied to the commit it drew.
- The `renders` workflow artifact holds all of it with `head/` and `base/`: `gh run download <run id> -n renders`.

One false alarm is known: the caret. A field that takes focus from another sometimes draws without its caret, so a
screen with a field in it (`kickoffs`, `list-filter`, `detail`) can come out "changed" on a PR that never touched it.
The report says where two pictures differ; a difference of some 60 pixels in a box 3 wide and 20 tall, at the end
of a field's text, is the caret and nothing else.

A run with a gap still writes and publishes all of this, then fails. The report then opens by saying that "no change"
is incomplete, and names the lines no picture drew.

What's left is judgment: whether a changed, new or removed screen is what the PR meant. Open every one of them. Having
that judged for you is `nickmeehan/fragments-home#31`.

## The variant map

`tmp/renders/variants.md` lists each view, the branches it can take and the pictures that drew each:

```
## ListView

`Fragments/PanelViews.swift`

- 77: `var body: some View {` — `list`, `list-title`, `list-filter` and 2 more
  - 79: `if model.fragments.isEmpty {` — `list-empty`
  - 85: `} else {` — `list`, `list-title`, `list-filter` and 1 more
    - 90: `if model.shown.isEmpty {` — `list-no-match`
```

`renders/variants.rb` writes it from the same counters as the gate, so it's what was drawn, not what someone
remembers drawing. Every run of the `renders` job shows it on the run's page and keeps it in the artifact. `main`'s
latest is the map of the app as it stands.

## The code

| File | What it knows |
| --- | --- |
| `picture.rb` | a PNG's pixels, and where two pictures differ |
| `screens.rb` | which of the four answers a screen gets |
| `coverage.rb` | which pictures drew each region of view code; the gaps |
| `variants.rb` | the variant map |
| `report.rb` | what a run has to say: `renders.json`, `summary.md`, `variants.md`, `report/` |
| `flow.rb` | the diagram above |

Ruby's standard library only. `bin/ci` runs `renders/test/`, which needs no Mac: the tests make their own pictures and
counters.
