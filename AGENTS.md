# AGENTS.md

Fragments: a macOS menu-bar app (Swift 6, SwiftUI + AppKit, macOS 14+) for hotkey-driven capture of thoughts that
become notes or Claude Code sessions. "Done" means `bin/ci` is green: run it before yielding work. Most rules are
enforced by tooling (hooks, `bin/ci` and its tests); this file holds only what a machine can't check.

## Before you change it

- `FragmentsCore/Sources/FragmentsAction/` is what people's own actions compile against: changing it changes a
  public interface (`Manifest.protocol`).
- Changing CI? `.claude/rules/ci.md` says how the workflow is laid out, and why.

## Verifying a change

Check each layer your change can break, cheapest first, and say in the PR what you ran and saw.

- `bin/ci`, locally, for every change.
- The UI tests and the renders run in CI on every PR, never locally: on a Mac they take over its keyboard and screen.
  Push, open the PR, then `gh pr checks --watch --fail-fast -i 2`. A failed job: `gh run view <run id> --log-failed`.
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
- One logical change per commit.
- Never weaken a gate to get green. Genuinely blocked? Stop and surface it with your analysis instead of routing
  around.
- Anything that needs the user's hands (Xcode sign-in, an OS upgrade for Rex) goes in your final message, with what
  to verify once it's done.
