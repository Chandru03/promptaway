# 2026-12-24, Chandru: notifications, a crash, and the Mac's screen

## Asked for
- Notifications when Claude asks something, also with the phone locked (agreed the day before).
- "Is it possible to also implement a remote desktop feature for my Z Fold 8", like Nimvo. List its features, say what fits, suggest what to build first. **Don't build anything yet.**

## Changed
- Android notifications: `Watch.kt`, and `GET /api/events?quiet=1` on the Mac.
- While a question is open, the prompt field is hidden, and the answer field stays above the keyboard with a Send key.
- Fixed: the Android app closed itself when a conversation was open twice on the Mac. It happened three times on Chandru's Fold.
- Fixed: a session could flash as read-only when its old process exited between two checks. Found because `shared_session.py` failed once in 132 looks.

## What went wrong
- Two test runs failed because Chandru, trying the new version on the Fold, moved the test's session to the phone and answered it. Test sessions show up in the installed app. That did prove moving and answering on the real phone.
- My first check that tapping the notification works was wrong: it tapped a row in the app. The emulator needed a PIN.

## Nimvo (nimvo.cwb.sh), from its site, guides and videos
iPhone and iPad only, Mac companion for macOS 26. $24.99 a year or $49.99 once. No relay: same Wi-Fi, Tailscale or a VPN.
- Screen: live picture up to 30 frames a second over Tailscale, zoom, several displays, an extra virtual display in the phone's shape, "use only" that display, lid closed on power, Mac sound.
- Input: trackpad with Mac gestures, full Mac keyboard, screen as trackpad, touch mode, physical keyboard and mouse, a toolbar with own shortcuts that follows the app in front.
- Half open: Mac on the upper half, keys or trackpad on the lower half. Also closed and fully open.
- More: dictation, phone as the Mac's microphone, clipboard both ways, files to the Mac, unlock with Face ID, sleep and wake, widgets, Siri, watch.

What we checked for building it: the Fold has low-latency hardware decoders for H.264, HEVC and AV1. This Mac is an M4 with ScreenCaptureKit and VideoToolbox. The app is signed with a fixed identity. From the network that evening, Tailscale reached the Fold only through a relay in Amsterdam, about 65 ms each way and back.

## Next
See STATUS.md.

## Later the same night: the Mac's screen, then control
- An agent fixed the "Claude Code stopped unexpectedly" banner after moving a session: SIGINT instead of SIGTERM, tested on a throwaway VS Code.
- Chandru tried the view-only screen on the Fold, then asked for a keyboard and trackpad like Nimvo's, "it has to look amazing", and then for 60 to 120 fps with the lowest latency.
- Built: `InputControl.swift` (pointer, keys, text, media keys), the deck on Android (`Deck.kt`, `Remote.kt`, `Screen.kt`), frame pacing by confirmations, the low-latency decoder, and the fastest refresh rate on the Fold.
- Nimvo's longer videos are on Vimeo, which refused automated downloads. Its demo clips, captions and guides were enough.
- Tested on the emulator with `PROMPTAWAY_SCREEN_TEST=1`, where the Mac draws a made-up screen and only logs input.

## Unlocking, a redesign, and sound
- Chandru asked for Nimvo's Face ID unlock, done with Android's fingerprint. Then for a better-looking deck after Nimvo's photos, then for the Mac's sound while sharing.
- Built `Vault.kt`, `POST /api/unlock`, lock state in the snapshot, a lock card over the screen, the redesigned deck, and `AudioShare.swift` with a player on Android.
- What went wrong: the platform fingerprint prompt crashed without `USE_BIOMETRIC`. A test of mine waited forever because `wait` in the shell also waited for the emulator it had started.

## Smoother sound
- The new build went on the Fold over Tailscale (`adb connect` to its Tailscale address; the office Wi-Fi keeps devices apart). Chandru heard the Mac's sound but said it crackled and lagged now and then, and should be as smooth as Spotify.
- The Fold's log showed about 50 pieces a second, but 56 of 184 stretches of 100 pieces took over 2.06 s, so pieces came late or were lost.
- Causes: the phone played each piece the moment it arrived, so any network hiccup ran the speaker dry, and it dropped pieces when the decoder was briefly busy. The Mac dropped sound whenever video filled the connection.
- Fixed: `SoundBuffer` in `Remote.kt` (adaptive wait, fades, catch-up), a speaker thread that knows what the speaker still holds, no dropping on either side. Five unit tests play made-up networks through it.

## Smoother video over a relay
- Chandru then found the video lagging and dropping: "it has to be perfectly smooth". The Fold's log showed freezes of 2 to 6 s, and Tailscale said "relay ams": the office Wi-Fi keeps devices apart, so everything went through Amsterdam.
- The Mac made it worse: frames unconfirmed after 1 s were counted as lost, so it kept sending into a stalled queue. Two rules for lowering quality fed on themselves on a busy link.
- Changed in `ScreenShare.swift`: no frame counted as lost before 5 s; skipped frames are forgotten explicitly (`forget`); limits by bytes and by the age of the oldest frame on its way; quality cut at once when round trips grow, to what got through, never below a third in one step; raised 15% a second after 3 calm seconds.
- Found while testing: the test screen skipped pacing entirely, so earlier pacing tests proved nothing. It now goes through the same path, and `PROMPTAWAY_SCREEN_TEST=busy` draws noise at 60 fps.
- A pretend relay in the scratchpad (limited reading, confirmations 65 ms late) measured, with a noise screen: 2 Mbit/s about 10 fps at 20 ms, recovering within 2 s after a 2 s stop; 8 Mbit/s about 20 fps at 50 ms; 48 Mbit/s 60 fps at 6 ms and 24 Mbit/s.
- Next: confirm on the Fold, and try for a direct Tailscale path in the office.

## A smaller picture on a slow link
- Chandru: "the video is lagging so much when I open an app", while the Mac itself is fast. The Fold's log: 60 fps on a calm screen, holes of 4 to 5 s at 2 to 7 fps when apps opened, and a typical 1.1 Mbit/s through the Amsterdam relay. Sound had no gaps.
- `ScreenShare` now changes the capture size with `updateConfiguration` when the bit rate stays under 3 Mbit/s, and `encode` starts a new encoder and a key frame when the size changes. The phone already handled a new size. Taps are fractions of the screen, so they're unaffected.
- On the pretend 2 Mbit/s relay with an app-like burst every 12 s: the first burst at full size froze for 1.6 s, later ones at half size stayed within about 0.3 s. A fast link stayed at full size and 60 fps. A link that turned fast was back at full size about 40 s later.
- `PROMPTAWAY_SCREEN_BURSTS=1` with `PROMPTAWAY_SCREEN_TEST=busy` draws changes for 2 s in every 12.
