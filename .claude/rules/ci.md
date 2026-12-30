---
paths:
  - ".github/**"
  - "ci/**"
  - "bin/ci"
---

# Adding a check to CI

`.github/workflows/ci.yml` is laid out so a run takes as long as its slowest piece. A new check keeps it that way:

- It is a job of its own, beside the others, so it answers as soon as it can: a quick check never waits on a slow one
  (`lint` beside `core`, in `checks.yml`). If it needs the app the UI tests drive, it `needs` `build` and picks the app
  up (`.github/actions/pick-up`). A build no other job needs, its own job makes, as `renders` does: a hand-over costs a
  job's start. Either build starts from main's (`.github/actions/kept-build`) and rebuilds only what changed.
- What it does is a step of `bin/ci` or a stage of a script, so it runs the same on a Mac. The workflow only says
  which job runs which.
- What comes out the same from one run to the next is kept under a name made from everything it was made from
  (`.github/actions/base-pictures` is the pattern), and its user must still be right when the kept copy is old.
- A change to nothing but `site/` skips `ci.yml`, on a PR and on main: the app is the same, so no Mac is asked for.
  `lint` and `core` are in `checks.yml`, which every change runs: a check main requires can't be in a workflow that
  gets skipped, as the PR would wait on it forever.
- `lint` and `core` run on Linux (`ubuntu-24.04`), as an agent's box does, so a change made on a Mac can't break
  `bin/ci` there. They are the checks main requires, and they never wait for a Mac. The core tests meet Apple's
  Foundation in `bin/ci` on a Mac, which the pre-push hook runs, and the app's builds compile Core against its SDK.
- Jobs that open the app run on Apple silicon, and so does `build`, which makes the app they open: on GitHub's Intel
  Macs, macOS freezes apps (actions/runner-images#14751) and takes their focus.
- GitHub drops a job no Mac took in 15 minutes, and the run goes red. To the jobs that need it, its result then reads
  `abandoned`, a word GitHub's docs leave out. `again` looks for that and starts `again.yml`, which waits for the run to
  end and has GitHub run its failed jobs again. It takes two workflows as a run can't be run again before it ends.
- GitHub runs five Mac jobs at once: `UI_MACS` for the UI tests and one for `renders`. A new Mac job beside them
  takes one of the UI Macs. A job that only gathers what others made (`ui`) runs on ubuntu: GitHub starts
  one in five to twenty seconds, and a Mac in two, but a run whose tests had all passed went red because its last job
  got no Mac. One that waits on a single thing another job keeps starts with the run, on ubuntu, and watches for it,
  as `report` does for renders' pictures.
