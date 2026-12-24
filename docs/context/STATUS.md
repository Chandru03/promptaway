# Status

Updated 2026-12-24. Mac app and first Android app, both 0.1.0. The Android app and session sharing are on the branch `android-app`.

## Works and was tested
- Mac app: menu bar, main window, login item, restart after a crash
- Lists every open Claude Code session, including ones in VS Code
- **One session shared by VS Code and the phone.** Prompts, replies, approvals and Stop go both ways, and the first answer wins. Tested with a stand-in editor and with the real extension in a separate VS Code profile. In Chandru's everyday VS Code, a session connected after a window reload.
- **Sessions closed on the Mac** in the last two weeks are listed on the phone, and a prompt continues the same conversation. Tested both ways with a stand-in editor.
- A shared session stays promptable through dropped connections, crashes and restarts, and never gets two Claude processes. Tested with a stand-in editor.
- **Moving a session to the phone** when it can't be joined, from VS Code or a terminal, at once or when its turn ends. Same conversation, no reload. Sending a message in the same VS Code tab takes it back, connected. Tested with the real extension in a separate profile and with a real terminal session.
- **Prompts while Claude works:** queued, listed, removable, or sent now. Running commands can move to the background. Tested on the server and the phone page. On Android the buttons are only built and unit-tested.
- **Android notifications** when an agent asks a question or needs permission, also with the phone locked. One: "This agent is waiting for your answer". Several: "3 questions are waiting". Tapping opens the question. Tested on the emulator with a PIN and in Doze, not yet on the Fold.
- Phone page and Android app: pair, read, prompt, approve, stop. Prompts written while the Mac is unreachable are sent once when it returns.
- Android on an emulator shaped like the Z Fold 8: two panes unfolded, one folded, a half-written prompt survives folding, and the session list can be hidden
- The Android app on Chandru's Z Fold 8: paired over Tailscale, and the session list shows on the inner screen
- Mac app memory: about 20 MB with sharing on. Idle CPU, measured before sharing was added: about 0.01 s in 35 s

- **The Mac's screen on the Fold**, at up to the display's rate (60 on Chandru's MacBook Air), with a Mac keyboard, a trackpad with Mac gestures, and typing with the phone's own keyboard. Chandru saw the picture on the Fold, at about 28 frames a second before the speed-up. The controls were tested on the emulator against the Mac's test mode, which posts nothing.

- **Unlocking the Mac with a fingerprint**, like Nimvo's Face ID. The password is kept only on the phone, encrypted with a key that opens only after the fingerprint or the phone's PIN. The Mac types it only at its lock screen. Tested on the emulator against the Mac's test mode.
- **The Mac's sound** while its screen is open, as Opus. Chandru heard it on the Fold, with some crackling and lag. A buffer that adapts to the network was added to fix that. Not yet confirmed on the Fold.
- The deck was redesigned after Nimvo's photos: a keyboard plate, capital letters, bare function icons, a voice button, and a smaller keyboard on the cover screen.

## Not tested yet
- Unlocking a real locked Mac
- The smoother sound and the new video pacing on the Fold. On a pretend 2 Mbit/s relay that stops for 2 s, the picture is current again within 2 s instead of trailing by 6. On a fast link it still runs at 60 fps.
- Controlling the real Mac from the Fold
- Longer everyday use of a shared session in Chandru's VS Code
- The Android scanner on a real code. Chandru's Fold is paired, but we didn't confirm how.
- Notifications on the Fold itself: Samsung's own battery rules, Tailscale while the phone sleeps, and the battery used
- Half-open postures and Deny on Android
- Whether Android's live connection closes in the background. The emulator showed 2 sockets left open, perhaps kept for reuse.
- Long unattended runs, real sleep and wake, and very large conversations
- Other people's Macs. The app isn't notarised.

## Known limits
- If the phone is in the middle of a turn in a reopened session, opening it in VS Code at that moment isn't handled beyond VS Code's own warning.
- If Promptaway's folder is moved while a session is open in VS Code, that session can't be joined until its window is reloaded. The same goes for a session started in the moment the app is being replaced.
- Sessions in a terminal, or opened in VS Code before connecting, must be moved to the phone before it can prompt them. That stops commands they left running in the background. VS Code shows no error any more (tested with the extension in a throwaway profile), and a message in the same tab takes the session back.
- After a session was used on the phone, the VS Code tab doesn't show those messages, though Claude remembers them. Not checked: whether reopening the tab shows them.
- While VS Code is connected, Claude Code can't read open tabs or terminal output by itself.
- Copies, new sessions and reopened sessions use the Mac's default Claude login.
- Notifications cover only agents that were busy when the app was closed, or started by a prompt just before. Sessions the phone can't prompt don't notify. iOS and the phone page have none.
- After a full restart, someone must log in to the Mac. Closing the lid makes it sleep.
- "Allow for this session" isn't offered on the phone. Each request is allowed once.

## Next
Chandru asked on 2026-12-24 for the Mac's screen to be as quick as possible (60 to 120 fps). Next for it: zoom that asks the Mac for a sharper part of the screen, and a direct connection when Tailscale has to use a relay.

Then:
1. Use the Android app over Tailscale for a few days, with VS Code connected.
2. iOS app on the API in `docs/API.md` (Hariharan). Prompts to a session with `promptMode` `copy` now need `"copy": true`.
3. Live sharing for terminal sessions, so they needn't move.

## Open questions
- Will this be released publicly? That decides on a relay instead of Tailscale, notarisation, and asking Anthropic in writing whether this kind of app is allowed.
