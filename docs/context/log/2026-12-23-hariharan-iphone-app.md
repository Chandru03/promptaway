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
- `scripts/shared_session.py` on Hariharan's Mac: 36 of 37 pass. The failure is the known one in STATUS.md.

## Differences from Android
- No half-open postures.
- iOS can't tell us whether Tailscale is installed, only whether it's on, so one button opens its App Store page.

## Next
See STATUS.md.
