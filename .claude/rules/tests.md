---
paths:
  - "FragmentsCore/Tests/**/*.swift"
  - "FragmentsUITests/**/*.swift"
---

# Tests

- Core tests use a temp `FragmentStore`; never the real `~/.fragments`.
- The UI test runner is sandboxed: it can't read the app's preferences, so check what the app shows or the files it
  writes in the temp folder.
- A test that can't run here is a `bin/ci --ui` step, not a deleted one.
