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
- `linux` runs `bin/ci` as an agent's Linux box does, so a change made on a Mac can't break it there. It takes no Mac
  and replaces nothing: `core` still runs on a Mac, where the app does.
- `lint` and `core` run on Intel Macs (`macos-26-intel`). In December 2026 GitHub ran short of Apple silicon ones and
  dropped any job that waited 15 minutes for one. Jobs that open the app stay on Apple silicon, and so does `build`,
  which makes the app they open: on GitHub's Intel Macs, macOS freezes apps (actions/runner-images#14751) and takes
  their focus.
- GitHub cancels a job no Mac took in 15 minutes, and the run goes red. `macs` (`ci/macs.rb`) watches every run and asks
  again for the jobs that got no Mac. `runs-on` says whose Macs each attempt asks: GitHub, then Avrea, then GitHub
  twice more. Where the next attempt asks somewhere else, `macs` stops waiting after 3 minutes. A job that ran and
  failed, or a run somebody cancelled, it leaves alone. A fork's PR only ever asks GitHub.
  A job that answers for others on ubuntu fails when theirs was dropped, so that it is asked for again with them, and
  is named in `ANSWER_FOR_OTHER_JOBS`.
- GitHub runs five Mac jobs at once. A Mac job that runs beside the UI tests takes one of their Macs (`UI_MACS`).
  `lint` ends before `build` does and takes none. `core` can outlast a build with nothing to compile, and then one
  UI Mac starts only once `core` ends. A job that only gathers what others made (`ui`) runs on ubuntu: GitHub starts
  one in five to twenty seconds, and a Mac in two, but a run whose tests had all passed went red because its last job
  got no Mac. One that waits on a single thing another job keeps starts with the run, on ubuntu, and watches for it,
  as `report` does for renders' pictures.
