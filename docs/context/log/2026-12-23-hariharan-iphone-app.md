# 2026-12-23, Hariharan: iPhone app

## What Hariharan wants
The Android app on iOS with the same design, installed on their own iPhone and not a simulator, and steps for setting up Tailscale.

## What changed
- New app in `ios/`, on the branch `ios-app`, which starts from `android-app`.
- New scripts: `install-ios.sh`, `ios_checks.sh`, `ios_screens.sh`. `make-icon.swift` also makes the iOS icon.
- The phone page offers "Open in the app" on iPhone and iPad too.

## What went wrong
- The phone refused the app, because a free Apple account allows 3 apps on a phone and it had 3. Which one to remove is Hariharan's choice.

## Differences from Android
- No half-open postures.
- iOS can't tell us whether Tailscale is installed, only whether it's on, so one button opens its App Store page.

## Next
See STATUS.md.
