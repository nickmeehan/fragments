---
paths:
  - "Fragments/**/*.swift"
---

# Fragments app — the shell

- Map events into `Key`, ask `AppModel`, perform the `Command`. No domain decisions here.
- Processes go through `Shell.run` (login-shell PATH); dictation tools, Wispr Flow among them, are programs
  `ActionHost` runs like actions.
- Nothing here needs a privacy grant: hotkeys are Carbon, and Wispr Flow starts from a URL. Keep it that way. The one thing it
  asks is to send notifications, for updates only, and everything works when that's turned down.
- Swift 6 strict concurrency: UI and model code is `@MainActor`; don't reach for `@unchecked`.
