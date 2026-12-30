---
name: verify-fragments
description: Verify the Fragments macOS menu-bar app through CI, never on this Mac. Push and open the PR, wait for the renders job's picture of every screen, download them, and read each by the answer bin/renders gave it (changed, net new, removed, no change). Use to prove a change someone can see, to check screens for a regression, or to walk a feature in features/.
---

# Verify Fragments

The harness is CI. The `renders` job builds the app, tours it (`Fragments/Snapshot.swift`) and saves a picture of each
screen. Then `bin/renders report` compares each picture with the PR base's, pixel by pixel. You drive the app by
changing code or the tour, pushing, and reading the pictures. This skill is the recipe for AGENTS.md's "Verifying a
change".

Nothing here opens the app on this Mac. The UI tests and the tour take over the keyboard and screen, so both are refused
here.

Run commands from the root of the fragments checkout. When `ruby -v` reports 2.6, the shell has a bare PATH: prefix
`git push` and other toolchain commands with `mise exec --`.

## Launch

1. Run `bin/ci` (AGENTS.md, "Verifying a change", first bullet).
2. Push the branch and open the PR. `ci.yml` runs only on PRs and on main. A PR that changes nothing but `site/` skips
   it, so it gets no renders.
3. Watch: `gh pr checks --watch -i 2`. The pictures are ready when the `renders` check ends, red or green.
4. A failed or cancelled job: see AGENTS.md's second bullet there (`--log-failed`, and `again` for a job that got no
   Mac). `again` runs the jobs again in the same run, so the run id stays the same.
5. Find the run id and the commit it pictured:

   ```bash
   gh run list -R nickmeehan/fragments -w ci -b <branch> -L 1 --json databaseId,headSha,status,conclusion
   ```

## Doctor

Run this before you read any picture:

```bash
gh auth status
gh api repos/nickmeehan/fragments/actions/runs/<run id>/artifacts --jq '.artifacts[] | select(.name == "renders") | "\(.name) expired=\(.expired) until \(.expires_at)"'
```

Healthy: `Logged in to github.com`, and one line `renders expired=false until <date>`. The `headSha` from Launch step 5
must also equal `git rev-parse HEAD`: a run on an older commit proves nothing about this one.

- No line: the renders job was cancelled, hasn't kept its pictures yet, or never ran. Watch again.
- `expired=true`: the artifact is past its 90 days. Push again for a new run.

After the download in Drive, check the report itself:

```bash
jq '{against, complete, error, gaps: (.gaps | length)}' tmp/renders/renders.json
```

Healthy: `complete: true`, `error: null`, `gaps: 0`. `against` is `origin/main` on a PR and `null` on main. Anything
else turns the `renders` check red, and "no change" is incomplete. `error` says where the tour stopped (so does
`head/error.txt`). Each gap names a branch of view code that no picture drew, with a `why`. The job keeps its pictures
even when it goes red.

## Drive

Download into a fresh folder:

```bash
rm -rf tmp/renders
gh run download <run id> -R nickmeehan/fragments -n renders -D tmp/renders
```

Remove the folder first: `gh` refuses one that holds an earlier download (`file exists`).

| Path | Holds |
| --- | --- |
| `head/<name>.png` | This commit's picture of each screen |
| `base/<name>.png` | The base's picture of each screen. On main, ignore it |
| `report/` | PR only: `report.md` and up to 50 pictures, with `<name>.before.png` beside changed ones |
| `renders.json` | Each screen's `name`, `answer`, `head`, `base` and `difference`, then `gaps` and `variants` |
| `summary.md` | Every screen under its answer. The renders job posts it on the PR as a comment |
| `variants.md` | Every branch of view code, and the screens that drew it |

A screen has one name everywhere: the PNG, `renders.json`, `summary.md` and `variants.md`.

List the screens that need eyes:

```bash
jq -r '.screens[] | select(.answer != "no change") | "\(.answer)  \(.name)  \(.difference // "")"' tmp/renders/renders.json
```

The answers are `changed`, `net new`, `removed` and `no change`. Main has no base to compare with, so there every answer
is `null` and this lists every screen.

Open each listed screen with the Read tool: `head/<name>.png` for changed and net new, `base/<name>.png` for changed and
removed. A `difference` gives the number of pixels that differ and the box around them, `[left, top, right, bottom]`.
Look there first.

A feature's screens are listed in its file in [`features/`](features/README.md). To find the screens that drew a line
of view code:

```bash
jq -r '.variants[] | select(.file == "Fragments/PanelViews.swift" and .line == 264) | .drawn_by[]' tmp/renders/renders.json
```

`variants.md` shows the same, but names at most three screens per line.

To see a state no screen shows, add a step and a picture to the tour in `Fragments/Snapshot.swift`, and push. A new
branch of view code that no picture draws turns the `renders` check red.

Pixels settle what changed. Whether a change was meant still needs eyes, which for now are yours. An agent job for that
part is planned.

## Evidence

The proof stays on GitHub: the run, its `renders` artifact (kept 90 days; Doctor prints the date) and the comment the
renders job posts on the PR. On a PR from this repo, the `report` job also puts `report.md`, with before and after
pictures, on the PR as its `renders` artifact.

In the PR, say what you ran and saw (AGENTS.md): the run id, each screen you opened, and what it showed.

A proof meets these standards:

- The pictures come from the run on the PR's head commit.
- Every changed, net new and removed screen was opened. For a changed one, both `head/` and `base/`.
- A screen your change should have changed but answers `no change` is a failure. Either the tour doesn't reach that
  state, or the change doesn't draw.
- A screen that changed and shouldn't have is a regression.
- What no screen shows stays unverified. Name it in the PR, with the reason.

## Cleanup

```bash
rm -rf tmp/renders
```

Nothing ran on this Mac, so there is nothing else to stop. The evidence stays on GitHub.

There are no helper scripts: `gh` and `jq` do all of it.
