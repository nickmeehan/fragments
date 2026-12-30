# Fragments verification map

This folder is the maintained source for verifying what Fragments' users see. Read this index first, then follow the
feature's file as the recipe. Each screen in it is a picture from the tour in `Fragments/Snapshot.swift`.

## Baseline preconditions

- A `ci.yml` run on the PR's head commit passed Doctor in `SKILL.md`, and its `renders` artifact is fresh in
  `tmp/renders`.
- `renders.json` says `complete: true`, with no gaps.
- The tour drew from `fixtures/`: five fragments, a `rex` stub that reports one blocked and one working session, a
  `releases.json` with a newer version, and the actions in `fixtures/actions` and `fixtures/dictation`. Dictation is
  off, and action choices stay in memory.

## Driving conventions

- You can't click or type into the app. The tour does that, and each recipe names the tour step behind a screen.
- To reach a state no screen shows, add a step and a picture to the tour, then push. Name the picture after its
  feature, as in `list-long`.
- Find a screen by name in `renders.json`: `jq '.screens[] | select(.name == "capture")' tmp/renders/renders.json`.
- Each recipe names the views that draw its screens. They are the headings in `variants.md`.

## Proof and skip reporting

- Open each screen you report with the Read tool. Say what it shows, not only its answer.
- On a PR, record the run id, each screen's answer and, for a changed one, its `difference` box.
- What no screen shows stays unverified, even when a nearby screen looks right. Name it and say why.
- Rex, Claude Code, Cowork and Wispr Flow exist only on Nick's Mac (AGENTS.md). What they do is never proved here.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph on what the user sees. Then come exactly four H2 sections,
in this order:

1. `Sub-features`: one line per screen, under the screen's name.
2. `How to get to it (user POV)`: every way a user reaches it.
3. `Driving it with CI`: starts with `Preconditions:`, then labelled bullets that each pair a tour step with the screen
   it draws and what the picture shows. It ends with how to find the screens and what a regression looks like.
4. `Gotchas`: traps that waste a run or make its proof wrong.

## Features

- [Capture panel](./capture.md): the draft, its hints, and `⌘K`'s list of actions to send it with.
- [Fragments list](./list.md): every fragment with its session state, filtering, titling, and a fragment opened.
- [Actions](./actions.md): the dictation tools and actions, chords, problems, and each action's settings.
- [Update](./update.md): the update panel, installing, and a failed install.
- [Menu and Settings](./menu-and-settings.md): the menu-bar menu, with and without an update, and the Settings window.

Not mapped yet, because no picture shows them:

- what a send does: the note it writes, the Rex session or Cowork task it starts
- the global hotkeys themselves, and dictation running
- downloading and installing an update
- typing into the Settings window
