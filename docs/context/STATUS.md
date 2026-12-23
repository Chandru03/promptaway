# Status

Updated 2026-12-23. Mac app, first Android app and first iPhone app, all 0.1.0. The Android app and session sharing are on the branch `android-app`. The iPhone app is for `ios-app`, which starts from it. Its code is still on Hariharan's Mac, not pushed yet.

## Works and was tested
- Mac app: menu bar, main window, login item, restart after a crash
- Lists every open Claude Code session, including ones in VS Code
- **One session shared by VS Code and the phone.** Prompts, replies, approvals and Stop go both ways, and the first answer wins. Tested with a stand-in editor and with the real extension in a separate VS Code profile.
- Phone page and Android app: pair, read, prompt, approve, stop. Prompts written while the Mac is unreachable are sent once when it returns.
- Android on an emulator shaped like the Z Fold 8: two panes unfolded, one folded, and a half-written prompt survives folding
- iPhone app: builds and signs for a real iPhone. Its logic, pairing, live updates and refusals pass against the real server, run on the Mac. All screens were checked as images, light and dark, iPhone and iPad sizes.
- Mac app idle with the window closed, measured before sharing was added: 19 MB, about 0.01 s of CPU in 35 s

## Not tested yet
- **The iPhone app on a real iPhone.** Hariharan's phone already had the 3 apps a free Apple account allows. So the camera, Keychain, local network permission, typing, sending a prompt and answering are untested there.
- Sharing with Chandru's everyday VS Code. It must be switched on under Sessions.
- The Android scanner on a real code. The camera view works, and reading a code passed as a unit test.
- The Android app over Tailscale, half-open postures, questions and Deny on Android, and its battery use
- Whether Android's live connection closes in the background. The emulator showed 2 sockets left open, perhaps kept for reuse.
- Long unattended runs, real sleep and wake, and very large conversations
- Other people's Macs. The app isn't notarised.

## Known limits
- Sessions in a terminal, or opened in VS Code before connecting, are read-only on the phone unless the person makes a copy.
- While VS Code is connected, Claude Code can't read open tabs or terminal output by itself.
- Copies and new sessions use the Mac's default Claude login.
- No push notifications.
- After a full restart, someone must log in to the Mac. Closing the lid makes it sleep.
- "Allow for this session" isn't offered on the phone. Each request is allowed once.

## Next
1. Use the Android app over Tailscale for a few days, with VS Code connected.
2. Install the iPhone app on Hariharan's phone, pair it over Tailscale and go through the untested list (Hariharan).
3. Sharing for terminal sessions.
4. Push notifications for "Claude needs you".

## Open questions
- Will this be released publicly? That decides on a relay instead of Tailscale, notarisation, and asking Anthropic in writing whether this kind of app is allowed.
