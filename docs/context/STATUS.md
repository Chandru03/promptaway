# Status

Updated 2026-12-25. Mac app, first Android app and first iPhone app, all 0.1.0. `main` holds everything since 2026-12-25: the `ios-app` branch was merged into it, with Chandru's `android-app`, `done-and-live` and `live-polish` inside. Start new branches from `main`. The iPhone app's folder is now `ios-app/` (it was `ios/`). The iPhone app has all of Android's features, and a new black and white design. Android, the Mac app and the phone page still have the old colours. Android and the phone page still lack files, away mode and Mac health.

## Works and was tested
- Mac app: menu bar, main window, login item, restart after a crash
- Lists every open Claude Code session, including ones in VS Code
- **One session shared by VS Code and the phone.** Prompts, replies, approvals and Stop go both ways, and the first answer wins. Tested with a stand-in editor and with the real extension in a separate VS Code profile. In Chandru's everyday VS Code, a session connected after a window reload.
- **Sessions closed on the Mac** in the last two weeks are listed on the phone, and a prompt continues the same conversation. Tested both ways with a stand-in editor.
- **Model, effort, mode and agents from the phone** (Mac, iPhone and Android). The choices come from each session's own Claude, changes go both ways with the editor, and a session opens again the way it was set. Tested live with a stand-in editor and with sessions the Mac app runs. The iPhone sheets were checked as images.
- **Skills on the phone** (Mac, iPhone and Android): typing `/` lists that session's own skills and commands, also for a new session, and tapping one adds it to the prompt. Running one was tested live in a stand-in editor's session and in a new session. The list was checked as images.
- **Photos, PDFs, CSV and other text files with a prompt** (Mac and iPhone): from the photo library, camera, Files or by pasting, also for new sessions and waiting prompts. Tested live with real Claude: in a stand-in editor's session and in new sessions, with a 9 MB PDF and a big table. The iPhone's part passes against the real server, and its screens were checked as images.
- **Plan usage on the phone** (Mac, iPhone and Android): `/usage` in a session, or Plan usage in the main menu, opens a window with the limits, what used them and the account. Tested live on the Mac's side, and the window was checked as images.
- **Android's versions of these** were driven on the emulator against a stand-in editor's session: sheets, chips, choosing a mode (the Mac switched), effort, naming an agent, the `/` list, `/usage` not sent as a prompt, the cover screen, and a new session. Not yet used on the Fold.
- A shared session stays promptable through dropped connections, crashes and restarts, and never gets two Claude processes. Tested with a stand-in editor.
- **Moving a session to the phone** when it can't be joined, from VS Code or a terminal, at once or when its turn ends. Same conversation, no reload. Sending a message in the same VS Code tab takes it back, connected. Tested with the real extension in a separate profile and with a real terminal session.
- **Prompts while Claude works:** queued, listed, removable, or sent now. Running commands can move to the background. Tested on the server and the phone page. On Android and iPhone the buttons are only built, checked as images (iPhone) and unit-tested.
- **Notifications on Android** when an agent asks a question or needs permission, also with the phone locked. One: "This agent is waiting for your answer". Several: "3 questions are waiting". Tapping opens the question. Tested on the emulator with a PIN and in Doze, not yet on the Fold.
- **"Tell me when it's done" on Android**: a bell in each session. The notification says how long it took, how many files changed and how the tests went, and opens a recap card with the files and Claude's question. The Mac's side was tested live with a stand-in editor, the phone's on an Android 17 foldable emulator with a pretend Mac. Not yet on the Fold.
- **Running agents as a live notification on the Fold**, with little animated bots in the status bar chip, the card and the lock screen's Now Bar. Seen on the Fold (cover screen) with made-up sessions: one, three and six at work, one waiting, all done, an error. Nothing overlaps, and the Now Bar shows no names. **Gemini's logo and glow are still there**, until the phone's developer switch for all apps is on.
- Phone page and Android app: pair, read, prompt, approve, stop. Prompts written while the Mac is unreachable are sent once when it returns.
- Android on an emulator shaped like the Z Fold 8: two panes unfolded, one folded, a half-written prompt survives folding, and the session list can be hidden
- The Android app on Chandru's Z Fold 8: paired over Tailscale, and the session list shows on the inner screen
- **The iPhone app's black and white design:** every screen, the app icon and the Lock Screen card. A bar at the bottom of the list opens the Mac's screen, away mode and a new session. A line drawing of the Mac shows whether it's reachable and its lid closed. Checked as 61 images: light and dark, a small and a large iPhone, iPad. The 182 checks still pass. **Not seen on a real iPhone yet.**
- iPhone app: builds and signs for a real iPhone. Its logic, pairing, live updates and refusals pass against the real server, run on the Mac. All screens were checked as images, light and dark, iPhone and iPad sizes.
- The iPhone app on Hariharan's iPhone: scanned the code, paired and shows the sessions
- **Notifications on the iPhone** in the first half minute after the app is left. The extra time from iOS, tested before, was removed on 2026-12-25, because iOS shows its own entry for it in the island.
- Mac app memory: about 20 MB with sharing on. Idle CPU, measured before sharing was added: about 0.01 s in 35 s

- **The Mac's screen on the Fold**, at up to the display's rate (60 on Chandru's MacBook Air), with a Mac keyboard, a trackpad with Mac gestures, and typing with the phone's own keyboard. On the Fold, through a Tailscale relay, 90 seconds of use ran at 58 frames a second (median) with no stops over 2 s and no gaps in the sound, and Chandru called it fast. The picture is at full size at rest, and smaller only while a lot moves on a busy slow link. Chandru called it fast but blurry at times, so a version that shrinks far less was installed on 2026-12-24 at 11:07. That one is **not yet seen on the Fold**. The controls were tested on the emulator against the Mac's test mode, which posts nothing.

- **Unlocking the Mac with a fingerprint**, like Nimvo's Face ID. The password is kept only on the phone, encrypted with a key that opens only after the fingerprint or the phone's PIN. The Mac types it only at its lock screen. Tested on the emulator against the Mac's test mode.
- **The Mac's sound** while its screen is open, as Opus. On the Fold, with a buffer that adapts to the network, its log showed no gaps in 3,500 pieces.
- **The Mac's screen on the iPhone**, with the same keyboard, trackpad, typing, sound and unlock card as Android. On Hariharan's iPhone 14 Pro Max, over Tailscale, a made-up screen that changes everywhere ran at 60 frames a second, about 58 ms behind, and the sound played with at most 2 short gaps in 16 s. Screenshots of the phone show the picture, keyboard and trackpad. Taps, a shortcut, typing in several scripts and the trackpad, driven by the app itself, reached the Mac. Input, the password's route and sound decoding pass against the real server in `ios_checks.sh`.
- **Away mode** (Mac and iPhone): started by hand for each trip, over when the person opens the lid and unlocks. The Mac works with its lid closed, also on battery, switches Low Power Mode on, joins the iPhone's hotspot, locks when the lid closes, and says "You can close your Mac now". Hariharan's Mac kept working with its lid really closed for 21 minutes on 2026-12-24, then a notification put it to sleep. The fix needs one approval on the Mac, given at 19:00 that day. A short trip on battery followed: the hotspot was joined in 7 s, the Mac locked, stayed awake with its lid closed for about 40 s, and could sleep again afterwards.
- **The screen of a closed Mac** (Mac side, so for both phones): while a phone watches, the Mac gets a display made of software, and locks again 20 s after the phone leaves, or when someone opens the lid. Checked on Hariharan's Mac with the lid open and a pretend lid: the display, its picture, dropouts, locking and removing it.
- **The bell, the recap, one window and the live agents on the iPhone**, as on Android. `ios_checks.sh` opens a made-up VS Code window through the real server, gives it the phone's shape, turns the phone and goes back. The wording and the choice of bots pass Android's own test cases. The screens and the Lock Screen card were checked as images. **Not used on a real iPhone yet.**
- After merging both branches, all live suites passed again, also `recap.py` and `files.py`. `phone_ui.py` ran in Chromium, because WebKit isn't installed on Hariharan's Mac.
- Unlocking Hariharan's Mac with Face ID, with its lid open, and sending a photo from the iPhone to a session.
- **Mac health** (Mac and iPhone): processor, memory, temperature, the highest of each, and the programs that use the most. During a trip the phone is told when one stays high.
- The deck was redesigned after Nimvo's photos: a keyboard plate, capital letters, bare function icons, a voice button, and a smaller keyboard on the cover screen.

- **Pinch the crab on the iPhone:** eight scenes for the Dynamic Island, the Lock Screen and three widgets (small, medium, Lock Screen), and crabs that run around the island inside the app. Checked on the Mac: the films as recordings, the rest as images, and the logic in `ios_checks.sh` (186 checks). **Installed on Hariharan's iPhone on 2026-12-25, not seen there yet.**

## Built, not installed anywhere yet
- **One window instead of the whole screen** (Mac, Android and iPhone): VS Code or Chrome, with a list when there are several windows. Tested on the emulator with made-up windows only.
- **New bots in the live notification**: one scene for each number of agents and each situation. Seen in frames that copy One UI's sizes.

## Not tested yet
- **The new design on a real iPhone:** the lid that follows a finger while pairing, the bar above the home indicator, large text sizes, VoiceOver
- **The list in the opened island (long press) on a real iPhone:** whether three sessions fit, and whether a tap on a line opens that session
- **The crabs on a real iPhone:** whether they move in the island and the widgets, how smoothly, the battery they use, whether they fit beside the camera, the still picture on the always-on display, and whether they stay for 10 minutes and then sleep with "Open to check". Around the island inside the app: whether they touch its edge. The island's place is worked out from the safe area and known only for the iPhone 14 Pro Max's size
- **On a real iPhone:** the Live Activity: whether iOS starts it as the app is left, the Dynamic Island in all its sizes, that no name shows on the Lock Screen, and that it goes when the app opens. The bell's notification with the phone locked. One window with real VS Code and Chrome.
- **On a real iPhone:** taking and pasting photos, and other files. How the real VS Code shows them.
- **Away mode for longer:** a notification arriving while the lid is closed (the bug the approval fixes), more than a minute with the lid closed on battery, whether Low Power Mode really switched on, and the phone's notifications, above all with the phone locked
- **The screen of a closed Mac with the lid really closed.** The first real try, on 2026-12-24 at 19:36, gave no picture and Face ID unlocked nothing, because we had turned the displays off to lock the Mac (see FINDINGS). The Mac now locks with its displays on. Checked only with the lid open, except the new lock itself, which hasn't run yet. Also not measured: battery and heat with the displays on
- Android's line about the battery and lid. It has tests, but wasn't built, because Hariharan's Mac has no Java.
- **On a real iPhone:** seeing and controlling the real Mac and hearing its sound, Face ID and saving the password, voice typing, zooming, and haptics. Hariharan's Mac still has to allow Screen & System Audio Recording and Accessibility.
- One-window mode with real VS Code and Chrome windows: the list, resizing and putting back, menus, taps, other desktops, full screen, external displays
- The new bots on the Fold: Now Bar, chip, card, locked panel, inner screen and light theme. Whether Gemini's look is gone from the Now Bar with "Live notifications for all apps" on.
- The bell and the recap on the Fold. For the live notification: the final version with real sessions, the notification panel on a locked phone (names must not show), the change between locked and unlocked, the inner screen, the always-on display, the battery it uses, and the phone without Gemini's flag
- Unlocking a real locked Mac
- Controlling the real Mac from the Fold
- **iPhone notifications** in the first half minute: the banner and sound themselves (Sleep Focus was on during the test), and tapping one
- On a real iPhone: waiting prompts, moving a session, Run in background, and the Send key in a question
- On a real iPhone: changing the model, effort or mode, the agent list, choosing a skill with `/`, and the usage window. Whether VS Code's own model label follows a change made on the phone.
- On a real iPhone: sending a prompt in a shared session, answering Claude, and local network permission
- Longer everyday use of a shared session in Chandru's VS Code
- The Android scanner on a real code. Chandru's Fold is paired, but we didn't confirm how.
- Notifications on the Fold itself: Samsung's own battery rules, Tailscale while the phone sleeps, and the battery used
- Half-open postures and Deny on Android
- Whether Android's live connection closes in the background. The emulator showed 2 sockets left open, perhaps kept for reuse.
- Long unattended runs, real sleep and wake, and very large conversations
- Other people's Macs. The app isn't notarised.

## Known limits
- Files can't be sent from Android or the phone page yet. `docs/API.md` has what they need. Excel and Word files are refused with a message.
- Pasting a photo works from the + menu, not by holding a finger on the text box.
- Away mode and Mac health aren't on Android or the phone page yet. `docs/API.md` has what they need. Android only shows the battery and "Lid closed".
- The hotspot can only be joined while the Mac is unlocked, because it's chosen in the Wi-Fi menu. If it drops during a trip, only macOS itself can join it again.
- Model, effort, mode, agents, skills and plan usage aren't on the phone page yet. `docs/API.md` describes what they need. Hariharan's Mac has no Java, so Android can't be built there.
- A session that was open in VS Code before the Mac app was updated can't have these changed until its window is reloaded. The phone says so.
- If the phone is in the middle of a turn in a reopened session, opening it in VS Code at that moment isn't handled beyond VS Code's own warning.
- If Promptaway's folder is moved while a session is open in VS Code, that session can't be joined until its window is reloaded. The same goes for a session started in the moment the app is being replaced.
- Sessions in a terminal, or opened in VS Code before connecting, must be moved to the phone before it can prompt them. That stops commands they left running in the background. VS Code shows no error any more (tested with the extension in a throwaway profile), and a message in the same tab takes the session back.
- After a session was used on the phone, the VS Code tab doesn't show those messages, though Claude remembers them. Not checked: whether reopening the tab shows them.
- While VS Code is connected, Claude Code can't read open tabs or terminal output by itself.
- Copies, new sessions and reopened sessions use the Mac's default Claude login.
- Notifications cover only agents that were busy when the app was closed, or started by a prompt just before. Sessions the phone can't prompt don't notify. The phone page has none.
- **iPhone notifications come only in about the first 30 seconds after the app is left.** Then iOS pauses it, and what was missed shows when it's opened. Only Apple's push service is dependable, which needs a paid developer account and a server of ours.
- On the iPhone the island, the Lock Screen and the widgets keep the last news for 10 minutes after the app was paused. In that time they can show work that has already ended.
- After a full restart, someone must log in to the Mac. Closing the lid makes it sleep, unless away mode is on.
- With the lid closed, the Mac's screen needs away mode and its approval. Other apps' windows may move when the display comes and goes.
- Without the approval, any notification, or pulling out an external display, can put a closed Mac to sleep. The app says so and doesn't claim it's ready.
- "Allow for this session" isn't offered on the phone. Each request is allowed once.

## Next
Decide whether Android, the Mac app and the phone page follow the iPhone's black and white design. Hariharan asked for the iPhone first.

Chandru asked on 2026-12-24 for the Mac's screen to be as quick as possible (60 to 120 fps). Next for it: zoom that asks the Mac for a sharper part of the screen, and a direct connection when Tailscale has to use a relay.

Then:
0. A longer trip in away mode, with a notification arriving while the lid is closed, then read the logs (see FINDINGS, macOS).
1. Use the Android app over Tailscale for a few days, with VS Code connected.
2. Allow the two permissions on Hariharan's Mac, then go through the untested list on their iPhone (Hariharan).
3. Live sharing for terminal sessions, so they needn't move.

## Open questions
- Will this be released publicly? That decides on a relay instead of Tailscale, notarisation, and asking Anthropic in writing whether this kind of app is allowed.
