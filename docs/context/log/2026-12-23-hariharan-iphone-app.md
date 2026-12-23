# 2026-12-23, Hariharan: iPhone app

## What Hariharan wants
The Android app on iOS with the same design, installed on their own iPhone and not a simulator, and steps for setting up Tailscale.

## What changed
- New app in `ios/`, on the branch `ios-app`, which starts from `android-app`.
- New scripts: `install-ios.sh`, `ios_checks.sh`, `ios_screens.sh`. `make-icon.swift` also makes the iOS icon.
- The phone page offers "Open in the app" on iPhone and iPad too.

## What went wrong
- The phone refused the app, because a free Apple account allows 3 apps on a phone and it had 3. Hariharan chose one to remove, and the app is now installed. Removing an app from the Home Screen isn't enough. It must be deleted.

- After pairing, no sessions showed. The Mac app had picked an old `claude` that can't list them, and hid the error. Fixed in `ClaudeCLI.choose`, and the Mac app now says when Claude Code is too old. This fix isn't pushed yet.

- Every session then offered only a copy, because all of them were opened before Connect. The iPhone app and Mac app didn't have Chandru's newer fixes yet. Merged `android-app` into `ios-app`, and brought closed sessions, the Mac's reasons (`note`) and the hidden session list to the iPhone app.
- `scripts/shared_session.py` on Hariharan's Mac: 36 of 37 passed at first. After merging Chandru's fix to the test, all 37 pass.

## Model, effort, mode and agents
Hariharan asked for model selection, an intuitive agent list, effort and mode. All four are in the Mac app and the iPhone app.
- Mac: `Setup.swift` is new. `ClaudeStream` asks and follows, the bridge passes on only what's needed, and `Hub` keeps the choice per session.
- iPhone: three buttons under the prompt open sheets, also for a new session. The session list says how many agents are working.
- A check found that a session closing in the middle of a change left the phone waiting 10 seconds. Fixed.
- All checks pass, and so do `settings.py` (new), `shared_session.py` and `integration.py`. `phone_ui.py` and the Android tests weren't run.
- **For Chandru:** the bridge now passes on all `task_…` messages, which your "Run in background" design needs. It doesn't allow `background_tasks` yet. The code isn't pushed yet, only these notes describe it.

## Differences from Android
- Android doesn't have model, effort, mode and agents yet.
- No half-open postures.
- iOS can't tell us whether Tailscale is installed, only whether it's on, so one button opens its App Store page.

## Next
See STATUS.md.
