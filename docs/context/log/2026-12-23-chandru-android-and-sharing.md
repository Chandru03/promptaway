# 2026-12-23, Chandru: Android app and shared sessions

## What Chandru wants
- An Android app in `android/`, in the same style as the Mac app, light on battery, and made for a Galaxy Z Fold 8.
- After trying it: a session opened on the phone must be **the same session** as in VS Code, always in step. Copies labelled "from your phone" were not wanted.
- Google Sans as the font in every app.
- Scanning inside the app, not in the camera app and browser.

## What changed
- New Android app in Kotlin and Compose.
- New `PromptawayBridge`, and a Connect button for VS Code under Sessions on the Mac.
- **API change:** a prompt to a session with `promptMode` `copy` is refused unless it has `"copy": true`.
- The phone page offers "Open in the app" on Android.
- Pairing on Android says when Tailscale is missing and links to it.
- Google Sans replaces the system fonts on the Mac, Android and the phone page. The iOS app can use `web/google-sans.ttf` too.

## What went wrong
- The phone page's security policy blocked the font until `font-src 'self'` was added.
- Pairing failed because Tailscale wasn't on the phone, and the app didn't say so.
- New messages could land out of view on Android. Fixed.
- Early tests ran against a test server on the real phone, so two prompts Chandru sent there went to copies.
- Earlier notes named the wrong VPN. It was ExpressVPN.
- The emulator overloaded the Mac after it slept. Stop it when a test ends.

## Next
See STATUS.md.
