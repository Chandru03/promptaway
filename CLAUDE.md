# Promptaway

Mac menu bar app that lets a paired phone use the Claude Code sessions on that Mac. Built by Chandru and Hariharan, each working with their own Claude Code. Order of work: Mac app, then iOS, then Android.

## Shared context

These files are the project's shared memory. They load automatically:

@docs/context/STATUS.md
@docs/context/DECISIONS.md
@docs/context/FINDINGS.md

Session notes are in `docs/context/log/`. The API that every phone app uses is in `docs/API.md`.

**At the start of a session:** run `git pull --ff-only`. If it can't fast-forward, tell the person instead of forcing it. Then read any log notes newer than your last one.

**Before a session ends, or after any meaningful piece of work:**
1. Add a note at `docs/context/log/YYYY-MM-DD-<name>-<topic>.md`, one new file per session so notes never conflict. Cover what the person asked for and why, what changed, what you learned, what failed, and what's next.
2. Update `STATUS.md` so it describes the project now. Replace old text rather than adding to it.
3. Add new choices to `DECISIONS.md` and new facts to `FINDINGS.md`. If a decision is reversed, edit its entry and say why.
4. Commit and push these files. Both owners have approved this for context files, so you don't need to ask. Pull and merge first if the push is refused. Never force-push.

Code changes follow the person's normal instructions. Prefer a branch and a pull request, because two people work here.

**Never put in this repo:** passwords, tokens, pairing links, email addresses, client names, raw session transcripts, or screenshots showing other projects. The repo is private today but may become public, and git history keeps everything. Remove or move `docs/context` and its history before that happens.

## Commands

- Build the app: `./scripts/build-app.sh`, result in `dist/Promptaway.app`
- Quick checks: `swift build && .build/debug/PromptawayChecks`
- End to end: `python3 scripts/integration.py` (spends a little of the person's Claude plan)
- Session sharing with a stand-in editor: `python3 scripts/shared_session.py`
- Model, effort, mode and agents: `python3 scripts/settings.py`. It can run beside the sharing test.
- Waiting prompts, and moving a session to the phone: `python3 scripts/queue_and_move.py`
- A closed Mac's screen: `.build/debug/PromptawayChecks display` and `… closed`. The Mac's screen flickers, so say so first. They never lock it.
- When work is done, and the recap: `python3 scripts/recap.py`. It can run beside the others.
- Photos, PDFs and CSV files: `python3 scripts/files.py`
- Phone page: `python3 scripts/phone_ui.py`
- Android: `cd android && ./gradlew :app:testDebugUnitTest :app:assembleRelease` with JDK 17. The debug build installs beside the real app as "Promptaway test".
- iPhone: `./scripts/install-ios.sh [Debug|Release]` builds and installs on the connected iPhone. Needs Xcode. `./scripts/ios_checks.sh` checks its logic and networking on the Mac in seconds. `./scripts/ios_screens.sh` draws its screens to `dist/ios-screens`. Neither needs a phone or simulator. `./scripts/ios_live.sh <device id>` shows a made-up Mac screen on a real iPhone, so ask first.
- Bots of Android's live notification: `python3 scripts/make-bots.py` (needs Pillow and img2webp).
- Pinch, the crab of the iPhone's island and widgets: `python3 scripts/make-crabs.py` (needs Pillow and fonttools). `--look <folder>` only draws previews.
- Mac screens as images: `./scripts/snapshots.sh`
- Restart the installed copy after a build, if "Comes back by itself" is on: `launchctl kickstart -k gui/$(id -u)/com.promptaway.mac.agent`

XCTest and Swift Testing need full Xcode, so checks are a plain executable for now.

## Where things are

- `Sources/PromptawayCore`: everything except the interface. `Hub` owns all state on one serial queue. `Runner` is one `claude` process. `Transcript` is the only place that knows the conversation file format. `API` and `HTTPServer` serve phones. `Files` keeps what they attach.
- `Sources/PromptawayBridge`: started by VS Code, once per conversation. `SharedSession` is the app's end of it, and `EditorSetup` edits VS Code's setting.
- `Sources/PromptawayLid`: runs only during a trip, and lets the lid put the Mac to sleep again if the app is gone. In the core, `Lid.swift` is the app's end, `Away.swift` is away mode, `PowerPermission.swift` is the one approval it needs, and `Health.swift` measures the Mac.
- `Sources/PromptawayDisplay`: a display made of software, in Objective-C because Swift can't call those classes. `SpareDisplay.swift` in the core uses it for the screen of a closed Mac.
- `android/`: the Android app. `AppModel.kt` holds the state, and `Conversation.kt` is a pure reducer.
- `ios-app/`: the iPhone and iPad app in SwiftUI. Files mirror the Android ones by name, so change both together. Only the look differs since 2026-12-24. `Reach.swift` works out why the Mac is out of reach. `Remote.swift` is the Mac's screen without any interface, `Player.swift` decodes, `Screen.swift` and `Deck.swift` draw. `Mac.swift` is away mode and Mac health. `Attach.swift` prepares files without any interface, and `Files.swift` picks and shows them. `Windows.swift` draws the choice of one window, whose logic is in `Remote.swift`. `Live.swift` puts the agents into words and pictures, and `LiveView.swift` shows them as a Live Activity. `ios-app/Live` is the extension that draws it and the widgets, and `ios-app/Shared` is what both use: `Film.swift` plays the crabs, `LiveCard.swift` draws the cards. `Around.swift` and `Lap.swift` let them run around the island inside the app. The look is its own, black and white: colours, buttons and icons are in `ios-app/Promptaway/Theme.swift`, and the drawing of the Mac is in `Figure.swift`.
- `Sources/Promptaway`: the SwiftUI menu bar app. Colours and motion are in `Theme.swift`.
- `web/`: the phone page. Plain HTML, CSS and JavaScript with no build step. Colours match `Theme.swift`.

## Rules that protect people

- Never read or store Claude credentials, and never modify the `claude` binary.
- Never start a second `claude` on a conversation that's open elsewhere. Join it through the bridge. If it can't be joined, the person can ask to move it, which closes the old process before ours starts.
- VS Code must keep working if Promptaway quits, hangs or is deleted.
- Never read a whole conversation file. They can exceed 1 GB.
- Every prompt carries an id, and the Mac must ignore repeats.
- Approvals show the full request. If text is cut, say how much.
- Only loopback, Tailscale and, when switched on, the local network may connect.
- No timers that redraw and no polling when an event exists. Idle cost is a feature.
