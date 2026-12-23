# Status

Updated 2026-12-23. Mac app and first Android app, both 0.1.0. The Android app and session sharing are on the branch `android-app`.

## Works and was tested
- Mac app: menu bar, main window, login item, restart after a crash
- Lists every open Claude Code session, including ones in VS Code
- **One session shared by VS Code and the phone.** Prompts, replies, approvals and Stop go both ways, and the first answer wins. Tested with a stand-in editor and with the real extension in a separate VS Code profile. In Chandru's everyday VS Code, a session connected after a window reload.
- Phone page and Android app: pair, read, prompt, approve, stop. Prompts written while the Mac is unreachable are sent once when it returns.
- Android on an emulator shaped like the Z Fold 8: two panes unfolded, one folded, and a half-written prompt survives folding
- The Android app on Chandru's Z Fold 8: paired over Tailscale, and the session list shows on the inner screen
- Mac app idle with the window closed, measured before sharing was added: 19 MB, about 0.01 s of CPU in 35 s

## Not tested yet
- Longer everyday use of a shared session in Chandru's VS Code
- The Android scanner on a real code. Chandru's Fold is paired, but we didn't confirm how.
- Half-open postures, questions and Deny on Android, and its battery use
- Whether Android's live connection closes in the background. The emulator showed 2 sockets left open, perhaps kept for reuse.
- Long unattended runs, real sleep and wake, and very large conversations
- Other people's Macs. The app isn't notarised.

## Known limits
- Only running sessions are listed. If VS Code closes, or a session's tab hasn't been opened since a reload, that session is missing from the phone.
- The phone's read-only message doesn't say when VS Code is already connected and only a window reload is missing.
- Sessions in a terminal, or opened in VS Code before connecting, are read-only on the phone unless the person makes a copy.
- While VS Code is connected, Claude Code can't read open tabs or terminal output by itself.
- Copies and new sessions use the Mac's default Claude login.
- No push notifications.
- After a full restart, someone must log in to the Mac. Closing the lid makes it sleep.
- "Allow for this session" isn't offered on the phone. Each request is allowed once.

## Next
1. Proposed, waiting for Chandru's answer: list recent closed sessions on the phone and continue the same conversation, since nothing else has it open.
2. Clearer wording when only a reload is missing.
3. Use the Android app over Tailscale for a few days, with VS Code connected.
4. iOS app on the API in `docs/API.md` (Hariharan). Prompts to a session with `promptMode` `copy` now need `"copy": true`.
5. Sharing for terminal sessions.
6. Push notifications for "Claude needs you".

## Open questions
- Will this be released publicly? That decides on a relay instead of Tailscale, notarisation, and asking Anthropic in writing whether this kind of app is allowed.
