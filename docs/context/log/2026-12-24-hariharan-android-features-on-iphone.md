# 2026-12-24, Hariharan: Android's features and fixes on the iPhone

## Asked for
Count how far `ios-app` was behind `android-app`, and bring all its fixes and features into the iPhone app. It was 3 commits behind: `ae913f3`, `29cdfa9` and `dd56dc4`.

## Changed
- Merged `android-app`. Eight files conflicted, and both sides' features were kept. Three things needed more than choosing a side:
  - Both branches had a `tasks` in the bridge. It's one list now, for agents and for commands that can move to the background.
  - An older bridge ignores `background_tasks`, so "Run in background" shows only when the bridge lists its tasks in its greeting.
  - After a session moves to the phone, the Mac sends its settings, so model, effort and mode can be chosen before the first prompt.
- iPhone: waiting prompts with Send now and Remove, sending with nothing typed, Run in background, moving a session instead of a copy, no prompt field while a question is open, a Send key in the answer field, repeated ids dropped, and notifications (`Watch.swift`).
- `queue_and_move.py` finds its sessions by the full path. By the last part only, two runs at once took over each other's sessions.
- `ios_checks.sh` uses port 4594, because `queue_and_move.py` uses 4595.

## Learned
- Notifications on iOS can't match Android's without a push server. See STATUS.md and DECISIONS.md.
- Once, a stand-in editor took more than 10 seconds to close in `queue_and_move.py`. It didn't happen in the next two runs, one of them beside three other suites.

## For Chandru
- Android still has the message order bug. See Known limits in STATUS.md.
- The bridge's greeting and the task list changed a little in the merge. The Android app needs no change for it.

## Next
See STATUS.md.
