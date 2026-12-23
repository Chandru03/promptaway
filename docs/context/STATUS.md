# Status

Updated 2026-12-24. Mac app, first Android app and first iPhone app, all 0.1.0. The Android app and session sharing are on the branch `android-app`. The iPhone app is on `ios-app`, which starts from it, together with the Mac side of model, effort, mode, agents, skills and plan usage.

## Works and was tested
- Mac app: menu bar, main window, login item, restart after a crash
- Lists every open Claude Code session, including ones in VS Code
- **One session shared by VS Code and the phone.** Prompts, replies, approvals and Stop go both ways, and the first answer wins. Tested with a stand-in editor and with the real extension in a separate VS Code profile. In Chandru's everyday VS Code, a session connected after a window reload.
- **Sessions closed on the Mac** in the last two weeks are listed on the phone, and a prompt continues the same conversation. Tested both ways with a stand-in editor.
- **Model, effort, mode and agents from the phone** (Mac and iPhone). The choices come from each session's own Claude, changes go both ways with the editor, and a session opens again the way it was set. Tested live with a stand-in editor and with sessions the Mac app runs. The iPhone sheets were checked as images.
- **Skills on the phone** (Mac and iPhone): typing `/` lists that session's own skills and commands, also for a new session, and tapping one adds it to the prompt. Running one was tested live in a stand-in editor's session and in a new session. The list was checked as images.
- **Plan usage on the phone** (Mac and iPhone): `/usage` in a session, or Plan usage in the main menu, opens a window with the limits, what used them and the account. Tested live on the Mac's side, and the window was checked as images.
- A shared session stays promptable through dropped connections, crashes and restarts, and never gets two Claude processes. Tested with a stand-in editor.
- Phone page and Android app: pair, read, prompt, approve, stop. Prompts written while the Mac is unreachable are sent once when it returns.
- Android on an emulator shaped like the Z Fold 8: two panes unfolded, one folded, a half-written prompt survives folding, and the session list can be hidden
- The Android app on Chandru's Z Fold 8: paired over Tailscale, and the session list shows on the inner screen
- iPhone app: builds and signs for a real iPhone. Its logic, pairing, live updates and refusals pass against the real server, run on the Mac. All screens were checked as images, light and dark, iPhone and iPad sizes.
- The iPhone app on Hariharan's iPhone: scanned the code, paired and shows the sessions
- Mac app memory: about 20 MB with sharing on. Idle CPU, measured before sharing was added: about 0.01 s in 35 s

## Not tested yet
- On a real iPhone: changing the model, effort or mode, the agent list, choosing a skill with `/`, and the usage window. Whether VS Code's own model label follows a change made on the phone.
- On a real iPhone: sending a prompt in a shared session, answering Claude, and local network permission
- Longer everyday use of a shared session in Chandru's VS Code
- The Android scanner on a real code. Chandru's Fold is paired, but we didn't confirm how.
- Half-open postures, questions and Deny on Android, and its battery use
- Whether Android's live connection closes in the background. The emulator showed 2 sockets left open, perhaps kept for reuse.
- Long unattended runs, real sleep and wake, and very large conversations
- Other people's Macs. The app isn't notarised.

## Known limits
- **Android bug, for Chandru:** in a long conversation, coming back to the app can put old messages below the newest one. `Conversation.loaded` adds everything that isn't in the latest 80 at the end. The fix is written for the iPhone app and the phone page, see `Conversation.swift` and its three checks.
- Model, effort, mode, agents, skills and plan usage aren't in the Android app or on the phone page yet. `docs/API.md` describes what they need. Hariharan's Mac has no Java, so Android can't be built there.
- A session that was open in VS Code before the Mac app was updated can't have these changed until its window is reloaded. The phone says so.
- If the phone is in the middle of a turn in a reopened session, opening it in VS Code at that moment isn't handled beyond VS Code's own warning.
- If Promptaway's folder is moved while a session is open in VS Code, that session can't be joined until its window is reloaded. The same goes for a session started in the moment the app is being replaced.
- Sessions in a terminal, or opened in VS Code before connecting, are read-only on the phone unless the person makes a copy.
- While VS Code is connected, Claude Code can't read open tabs or terminal output by itself.
- Copies, new sessions and reopened sessions use the Mac's default Claude login.
- No push notifications.
- After a full restart, someone must log in to the Mac. Closing the lid makes it sleep.
- "Allow for this session" isn't offered on the phone. Each request is allowed once.

## Next
Chandru's requests from 2026-12-23, designed but no code yet:
- **Notifications** when Claude asks something, also with the phone locked: "This agent is waiting for your answer", or "3 questions are waiting". Tapping opens the question, and the keyboard behaves when typing.
- **Sending while Claude works:** queue the next message and show it as queued, send again to force it through at once, a visible Stop button, and a button to move the running task to the background.
- **Also:** a session that can't be prompted still shows a text field on Android. Hide it.

Design:
- `Hub` holds the queue and saves it, so it can be seen, removed and kept through a restart. It sends the next message when the turn ends. "Send now" interrupts, then sends that one first.
- "Run in background" shows only while a command can be moved. The bridge must pass on the task messages and allow `background_tasks`.
- Notifications: Chandru agreed that Android stays connected in the background only while a session is working or waiting for an answer, through a foreground service, then disconnects. That connection gets only changes that matter, with rare pings. Notifications hide the question's text on the lock screen.

Then:
1. Use the Android app over Tailscale for a few days, with VS Code connected.
2. Go through the untested list on Hariharan's iPhone (Hariharan).
3. Sharing for terminal sessions.

## Open questions
- Will this be released publicly? That decides on a relay instead of Tailscale, notarisation, and asking Anthropic in writing whether this kind of app is allowed.
