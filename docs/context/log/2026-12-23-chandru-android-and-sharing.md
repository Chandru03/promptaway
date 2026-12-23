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

## First real use
- After pressing Connect, every session still offered a copy, because all of them had started earlier. Reloading the VS Code window fixed it. The app should make that step clearer.
- After a reload, a session starts again only when its tab is opened, so the others were missing from the phone.
- Chandru's worry: nobody can reload windows while the Mac is at the office. It's needed only once, but closed sessions couldn't be reached from the phone. Now they can.
- Chandru also asked for a side panel that can be hidden on the unfolded screen. Done, tested on the emulator only.
- Looking for closed sessions first took the Mac app to 50 MB, because every file's text was held until the end. Reading each one in its own `autoreleasepool` brought it back to about 20 MB.

## "This session started before VS Code was connected"
Chandru saw this at random. Causes found by reading the code and the running processes:
- A dropped connection or an app restart showed the same message, and prompts were refused meanwhile. Rebuilding the app while Chandru was using it may have set this off.
- Promptaway's own `claude`, left from before a restart, was taken for someone else's session.
- For sessions opened before Connect the message was true, and they still need one reload.
Also fixed on the way: a prompt just as a quiet process closed could start a second one beside it, and a failed send was reported as sent.
A mistake of mine in the new test (it stopped an old server object and waited for the new one) looked like a hang in the app.

## Voice notes, and a Mac nobody can reach
- Chandru sent two Tamil voice notes: notify when Claude asks something, also when locked, and let prompts wait while Claude works, with force, Stop and background. Local speech models handled the Tamil badly, so Chandru pasted a transcript.
- This chat itself was started before Connect, so the phone couldn't prompt it. My answer was "reload the window", and Chandru rightly said that's no use when the Mac is at the office. So a session can now be moved from the phone.

## Next
See STATUS.md.
