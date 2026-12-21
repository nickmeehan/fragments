# AGENTS.md

Fragments: a macOS menu-bar app (Swift 6, SwiftUI + AppKit, macOS 14+) for hotkey-driven capture of
thoughts that become notes or Claude Code sessions. "Done" means `bin/ci` is green. Most rules are
enforced by tooling (hooks, bin/ci); this file holds only what a machine can't check.

## Layout

- `FragmentsCore/` — Swift package, zero dependencies, pure logic: `FragmentStore` (the ~/.fragments folder),
  `AppModel` (the panel state machine), `ActionCatalog` (which actions capture offers), `ActionBuild` (how they
  compile), `LoginShell` (how the app runs a program with the user's PATH), `KeyCombo`. Everything here runs under
  `swift test` in seconds. Put logic here first.
- `FragmentsCore/Sources/FragmentsAction/` — what every action imports: `Fragment`, `Session`, the
  `OpenAction`/`RunAction`/`LaunchAction` protocols and `DictationTool`, `ReportsState`/`WatchesState` and the `Report`
  a launch gives on where its fragment stands, `@Setting`, the JSON both sides speak. Foundation only: the app
  ships it as source and compiles it with the user's `swiftc`, so it must build on its own. Changing it changes a
  public interface (`Manifest.protocol`).
- `FragmentsCore/Actions/*.swift` — the bundled actions, one file each (Cowork, which hands the thought to a Claude
  Cowork task and opens that task again; Rex, which starts your coding agent, Claude Code unless you set another
  command, in a Rex session), exactly like a user's `~/.fragments/actions/*.swift`. The app compiles both the same way
  (`ActionBuild`, `Fragments/ActionHost`). An action's id is its file's name, lowercased: `Rex.swift` is `rex`.
- `FragmentsCore/Dictation/*.swift` — the bundled dictation tools (Wispr Flow), like a user's
  `~/.fragments/dictation/*.swift`: started as a fragment opens, not on a chord. Kept apart from the actions; the
  folder says which a file is.
- `Fragments/` — the app shell: hotkeys (Carbon), the floating panel, SwiftUI views, Settings,
  process execution. Thin; it maps events into Core and performs Core's Commands.
- `FragmentsUITests/` — XCUITests that press real keys in the built app (`bin/ci --ui`).
- `fixtures/` — the fragments and actions `bin/renders` draws: a note, two titled Rex launches, a Cowork hand-off, a long
  one; an action with a setting of each kind, and one that doesn't compile; a dictation tool; `releases.json`, GitHub's list of releases
  for the update view; `rex`, a stand-in that says Claude waits on you in one Rex launch and works in the other.
- `renders/` — what `bin/renders` says about its pictures, in Ruby (standard library only): each screen's answer
  against the base, which picture draws each branch of view code, the report.
- `ci/` — what CI works out before it runs anything, in Ruby (standard library only): how the UI tests are split over
  Macs, and each file's time made from what is in it, so a build kept from another run rebuilds only what changed.
  Its tests also hold the rules the workflow and the sources keep that no compiler checks.
- `project.yml` — XcodeGen spec; the .xcodeproj is generated and git-ignored. Never edit the project
  file by hand; add files to disk and regenerate (`bin/setup`).
- Fragments on disk: `~/.fragments/<id>.md` with YAML-ish front matter; `~/.fragments/actions/*.swift` are the
  user's actions, compiled into `~/Library/Caches/Fragments/actions/`, and `~/.fragments/dictation/*.swift` their
  dictation tools, into `~/Library/Caches/Fragments/dictation/`. Preferences store only what you changed; `actions`
  and `dictation` hold your choices per action and per tool, as JSON. Override with `FRAGMENTS_DIR` (tests do),
  `rex` with `FRAGMENTS_REX` (UI tests and `bin/renders` point it at a stand-in), `open` with `FRAGMENTS_OPEN` (Cowork's, and the
  app's when it brings an action's app to the front; core and UI tests), and Claude's cache with
  `FRAGMENTS_CLAUDE_CACHE` (core tests). Only a Release build asks GitHub for a newer release;
  `FRAGMENTS_RELEASES` names a file of GitHub's releases JSON to read instead (renders).

## Commands

- `bin/ci` — format, lint, comments, core tests, renders tests, ci tests, app build; `bin/ci --ui` — the app and its
  UI tests built, then run (CI only, see below); `bin/ci STEP...` — only the steps named, which is how each of CI's
  jobs runs its own
- `bin/check-comments` — fails on a code comment: say it in a name, in code or in a check. A shebang, a magic comment,
  a linter directive and the `///` doc comments of `FragmentsAction`'s public interface stay.
- `bin/run [--capture|--list]` — build and relaunch the app
- `swift test --package-path FragmentsCore` — fast loop for Core
- `open 'fragments://new?text=hi'` / `open fragments://list` — drive a running app from a shell
- `bin/renders [--against REF]` — every screen drawn by the app itself from `fixtures/` (the panel's modes and their
  variants, the menu bar item's menu, the Settings window) into `tmp/renders/head/`, and `variants.md`: which picture
  draws each branch of view code. With `--against`, REF's into `base/` and every screen's answer (no change, changed,
  net new, removed) in `summary.md` and `report/`. Unchanged screens come out identical. Fails when a branch of view
  code ran for no picture. Uses the app's `--snapshot DIR` mode. CI only, see below, where its stages (`build`,
  `tour`, `base REF`, `report`) run on different machines.
- `bin/check-rex` — the real Rex and Claude Code, driven like ⌘⇧↩, ↩ and ⌘D with a harmless prompt (Nick's Mac only)

## Verifying a change

Check each layer your change can break, cheapest first, and say in the PR what you ran and saw.

- `bin/ci`: logic, every keystroke in `AppModel`, each bundled action against a stand-in. Every change, locally.
- The UI layers run in CI on every PR, never locally: on a Mac they take over its keyboard and screen. Push, open the
  PR, then `gh pr checks --watch --fail-fast -i 2`: every job answers on its own, lint within seconds, and this stops
  at the first that fails, two seconds after it does. A failed step's errors are marked on their lines of the PR's
  files too.
  - `bin/ci ui-test`, the `ui tests` jobs: the real app with real key presses (capture, list, hotkey, ⌘K, ⌘,, launch →
    attach, Rex against a stand-in). Four Macs run a share each, and the `ui` job says whether all passed and every
    test ran, each on one Mac. Any change to `Fragments/`, a view or an action. When it fails:
    `gh run view <run id> --log-failed`, and `gh run download <run id> -n ui-test-results` for the result bundles.
  - `bin/renders`, the `renders` job: its PR comment names every screen under its answer, and the
    `report` job puts their pictures on the PR as its `renders` artifact. Run
    `gh run download <run id> -n renders -D tmp/renders` and open every changed, new and removed PNG. A change someone
    can see goes in front of Nick as these renders, never as a mock-up; a screen that changed and shouldn't have is a
    regression. The job fails when a view has a branch no picture draws: the log names the line, and the fix is a
    step and a picture in the tour (`Fragments/Snapshot.swift`), never a narrower check.
- Rex, Claude Code, Cowork and Wispr Flow exist only on Nick's Mac. A change to how Rex is driven: `bin/check-rex`
  there, or ask Nick to run it.

## Adding a check to CI

`.github/workflows/ci.yml` is laid out so a run takes as long as its slowest piece. A new check keeps it that way:

- It is a job of its own, beside the others, so it answers as soon as it can: a quick check never waits on a slow one
  (`lint` beside `core`). If it needs the app the UI tests drive, it `needs` `build` and picks the app up
  (`.github/actions/pick-up`). A build no other job needs, its own job makes, as `renders` does: a hand-over costs a
  job's start. Either build starts from main's (`.github/actions/kept-build`) and rebuilds only what changed.
- What it does is a step of `bin/ci` or a stage of a script, so it runs the same on a Mac. The workflow only says
  which job runs which.
- What comes out the same from one run to the next is kept under a name made from everything it was made from
  (`.github/actions/base-pictures` is the pattern), and its user must still be right when the kept copy is old.
- GitHub runs five Mac jobs at once. A Mac job that runs beside the UI tests takes one of their Macs (`UI_MACS`).
  `lint` ends before `build` does and takes none. `core` can outlast a build with nothing to compile, and then one
  UI Mac starts only once `core` ends. A job that only gathers what others made (`ui`) runs on a Mac too, the one
  the job before it gave back: GitHub starts a Mac in two seconds and an ubuntu runner in five to twenty. One that
  waits on a single thing another job keeps starts with the run, on ubuntu, and watches for it, as `report` does for
  renders' pictures.

## Judgment (what tooling can't check)

- Surface assumptions before building. Multiple readings of the task? Name them and pick one out
  loud, or ask. Simpler approach? Say so; push back.
- Changes are surgical: every changed line traces to the task. When a change exposes a design
  problem, propose the refactor; don't do it unbidden.
- New module or interface? Sketch two approaches and pick with reasons (design-it-twice).
- Side effects (processes, key events, windows) stay in `Fragments/`; state and decisions stay in
  `FragmentsCore/` where they are testable.
- Commits follow Conventional Commits v1.0.0 (`feat:`, `fix:`, `docs:`, `refactor:`, `test:`,
  `chore:`), imperative mood, one logical change each.
- Never weaken a gate to get green: no disabled tests, no `swift-format-ignore`, no skipped steps.
  Genuinely blocked? Stop and surface it with your analysis instead of routing around.
- Anything that needs the user's hands (Xcode sign-in, an OS upgrade for Rex)
  goes in your final message, with what to verify once it's done.
