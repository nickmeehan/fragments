# AGENTS.md

Fragments: a macOS menu-bar app (Swift 6, SwiftUI + AppKit, macOS 14+) for hotkey-driven capture of thoughts that
become notes or Claude Code sessions. Most rules are enforced by tooling (hooks, `bin/ci` and its tests); this file
holds only what a machine can't check.

## Before you change it

- `FragmentsCore/Sources/FragmentsAction/` is what people's own actions compile against: changing it changes a
  public interface (`Manifest.protocol`).
- Changing CI? `.claude/rules/ci.md` says how the workflow is laid out, and why.

## Verifying a change

Check each layer your change can break, cheapest first, and say in the PR what you ran and saw.

- `bin/ci`, locally, for every change. On Linux it checks what needs no Mac and names what it left to CI.
  `git push` runs it too and refuses a red one: push one branch at a time, checked out, with everything committed.
- The UI tests and the renders run in CI on every PR that changes more than `site/`, never locally: on a Mac they take
  over its keyboard and screen. Push, open the PR, then `gh pr checks --watch -i 2`. A failed job:
  `gh run view <run id> --log-failed`. A cancelled one got no Mac, and `again` asks for it up to three more
  times: wait a minute, then watch again.
- A change someone can see goes in front of Nick as the PR's renders, never as a mock-up: run
  `gh run download <run id> -n renders -D tmp/renders` and open every changed, new and removed PNG. A screen that
  changed and shouldn't have is a regression.
- Rex, Claude Code, Cowork and Wispr Flow exist only on Nick's Mac. A change to how Rex is driven: `bin/check-rex`
  there, or ask Nick to run it.

## Judgment

- Surface assumptions before building. Multiple readings of the task? Name them and pick one out loud, or ask.
  Simpler approach? Say so; push back.
- Changes are surgical: every changed line traces to the task. When a change exposes a design problem, propose the
  refactor; don't do it unbidden.
- New module or interface? Sketch two approaches and pick with reasons (design-it-twice).
- State and decisions go in `FragmentsCore/`, where they're tested; `Fragments/` only performs them.
- Never weaken a gate to get green. Genuinely blocked? Stop and surface it with your analysis instead of routing
  around.
