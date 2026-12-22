---
paths:
  - "Fragments/**/*.swift"
---

# Fragments app — the shell

- Map events into `Key`, ask `AppModel`, perform the `Command`. No domain decisions here.
- Nothing here needs a privacy grant, and it stays that way. The one thing the app asks is to send notifications, for
  updates only, and everything works when that's turned down.
