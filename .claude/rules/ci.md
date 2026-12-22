---
paths:
  - ".github/**"
  - "ci/**"
  - "bin/ci"
---

# Adding a check to CI

`.github/workflows/ci.yml` is laid out so a run takes as long as its slowest piece. A new check keeps it that way:

- It is a job of its own, beside the others, so it answers as soon as it can: a quick check never waits on a slow one
  (`lint` beside `core`). If it needs the app the UI tests drive, it `needs` `build` and picks the app up
  (`.github/actions/pick-up`). A build no other job needs, its own job makes, as `renders` does: a hand-over costs a
  job's start. Either build starts from main's (`.github/actions/kept-build`) and rebuilds only what changed.
- What it does is a step of `bin/ci` or a stage of a script, so it runs the same on a Mac. The workflow only says
  which job runs which.
- What comes out the same from one run to the next is kept under a name made from everything it was made from
  (`.github/actions/base-pictures` is the pattern), and its user must still be right when the kept copy is old.
- The Macs are Intel (`macos-26-intel`). In December 2026 GitHub ran short of Apple silicon ones and dropped any job that
  waited 15 minutes for one. Nothing here depends on the kind: scripts build for the Mac they're on, and what is kept
  is kept per kind. macOS's icon service crashes on them, so any job that opens the app
  switches it off (`.github/actions/no-icon-service`). To go back, change `runs-on` and drop that action.
- GitHub runs five Mac jobs at once. A Mac job that runs beside the UI tests takes one of their Macs (`UI_MACS`).
  `lint` ends before `build` does and takes none. `core` can outlast a build with nothing to compile, and then one
  UI Mac starts only once `core` ends. A job that only gathers what others made (`ui`) runs on a Mac too, the one
  the job before it gave back: GitHub starts a Mac in two seconds and an ubuntu runner in five to twenty. One that
  waits on a single thing another job keeps starts with the run, on ubuntu, and watches for it, as `report` does for
  renders' pictures.
