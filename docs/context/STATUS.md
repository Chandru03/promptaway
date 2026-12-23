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

## Not tested yet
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
Asked for by Chandru on 2026-12-24, researched but not started, waiting for a decision:
- **The Mac's screen on the Fold**, with a Mac keyboard and trackpad on the lower half when it stands half open, like Nimvo (iPhone only). See the log note of that day.

Then:
1. Use the Android app over Tailscale for a few days, with VS Code connected.
2. iOS app on the API in `docs/API.md` (Hariharan). Prompts to a session with `promptMode` `copy` now need `"copy": true`.
3. Live sharing for terminal sessions, so they needn't move.

## Open questions
- Will this be released publicly? That decides on a relay instead of Tailscale, notarisation, and asking Anthropic in writing whether this kind of app is allowed.
