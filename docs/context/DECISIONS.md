# Decisions

Newest first. Edit an entry if it changes, and say why.

| Decision | Why |
|---|---|
| The iPhone app asks iOS for extra time (`BGContinuedProcessingTask`) to notify, only while Claude is working or waiting | iOS has no service like Android's. Hariharan asked for all Android features. It's the only way without a push server and a paid account. Tricks such as silent audio or location would misuse the system. On iOS 18 to 25 the app has about 30 seconds. |
| While that time runs, the iPhone app reports progress every 5 seconds | An exception to "no timers": iOS ends a task whose progress stands still. It shows time passed, because nobody knows how long Claude needs. |
| A bridge says in its greeting which newer requests it understands (`setup`, `usage`, `tasks`) | It lives as long as its session, so an older one can be running after an update. The phone then doesn't offer what it would ignore. |
| `/usage` opens a window on the phone and is never sent as a prompt | Hariharan asked for a window like VS Code's. It works while Claude is busy and leaves the conversation alone. |
| Usage is asked from the session's own Claude, and nothing is stored | Sessions can have different logins. The account's email and plan go only to a paired phone that asks. |
| The `/` list leaves out `clear`, `model`, `effort` and commands for the Mac's own window | `clear` moves to another conversation, which would strand the phone. Model and effort have buttons, and changing them by command isn't announced, so the phone would show the old ones. Typing them by hand still works. |
| The phone offers only the models, efforts and modes that the session's own Claude reports | VS Code and the terminal can have different versions with different models. A list in the app would be wrong for one of them. |
| Bypass permissions can't be chosen on the phone. The Mac app and the bridge both refuse it | A phone that can switch off every question is too much to lose with the phone. It's still shown if the Mac chose it. |
| The bridge rebuilds each settings request from known parts, and passes on only the model and effort from Claude's settings | The full reply can hold the person's keys. |
| "Agents" on the phone means the helpers Claude starts inside a session: working now, finished, and a list to ask one by name | Hariharan asked for an intuitive agent list. This was our reading of it. Choosing one adds `@agent-<name>` to the prompt. |
| Google Sans everywhere, with a fixed-width font for code | Chandru asked for it. It's under the Open Font License. `scripts/make-font.py` trims it from 5 MB to 318 KB (Latin, Greek, Cyrillic, Vietnamese), and other scripts use the system font. The trimmed file is named "Promptaway Sans" inside, because Google Sans is a trademark and this is a modified version. |
| Android stays connected in the background only while Claude is working or waiting for an answer | Chandru wants a notification when Claude asks something, and low battery use. A foreground service (`Watch.kt`) starts when the app is left and ends 20 s after the last agent is done. Work started at the Mac while the app is closed won't notify. |
| Notifications never contain the question or command, and have no Allow button | Android shows contents on a locked screen unless the owner turned that off, and an app can't force it. Approvals must show the full request, which a notification can't. |
| A shared session stays promptable while its connection is being repaired, and prompts wait up to 10 seconds | Chandru saw sessions turn read-only at random and called it a reliability bug. Only a session that can't be joined for 10 seconds says so. |
| The Mac writes the reason a session can't be prompted (`note`) | The phones guessed "started before VS Code was connected", which was often wrong. One wording for every app. |
| The phone lists sessions closed in the last two weeks and continues them, same id | VS Code may be closed while the Mac is at the office. The Mac asks `claude agents` again just before opening one, and lets go of it when someone opens it in an editor, so two processes don't share a conversation. Sessions run by scripts (`sdk` entry points) are left out. |
| The Android session list can be hidden on the wide screen, and stays that way | Chandru asked for it. A dot on the button shows when a hidden session needs an answer. Half open like a book, both panes always show. |
| Share VS Code's own session through a bridge (`claudeCode.claudeProcessWrapper`) | Chandru tested copies and rejected them: phone and Mac must always be in step. VS Code's documented setting starts Claude Code through our small bridge, so both sides use one process. Replaces "continue in a copy". |
| A session we can't join can be moved to the phone. Phones no longer offer copies | Chandru: "if my mac was in office what would i do". A reload needs someone at the Mac. On request the Mac closes the old process, then continues the same conversation, so there's never a second one. It works for terminals too. The API can still make a copy. |
| Promptaway holds waiting prompts, not Claude | They can be seen, removed, and survive a restart. Stop, or a turn that ends in an error, holds the queue until the person decides. |
| Sending again with nothing typed pushes the first waiting prompt through | It's how Chandru already works in Claude Code. |
| Connecting VS Code is a button, never automatic | It changes a file that belongs to the user, and Claude Code can't read open tabs or terminal output while it's on. |
| VS Code points at a script in Application Support, not into the app | Deleting or moving Promptaway must never break Claude Code. The script then runs `claude` directly. |
| The bridge accepts only the Promptaway app beside it | Otherwise a command Claude runs could join and approve its own requests. |
| Android: Compose, Material 3, `HttpURLConnection`, no networking library | Small and quick to start. |
| Android scans the code itself with CameraX and ZXing | The camera app opened the browser instead of the app. This is the exception to "no third-party dependencies", and adds about 1 MB. |
| iPhone app: SwiftUI, iOS 18 or later, no third-party code | Hariharan asked for the Android app's design and behaviour on iOS. Same colours, type, wording and rules. Differences follow iOS: swipe from the left edge goes back, and menus and alerts are the system's. |
| Each developer's iPhone build has its own app id, ending in their team id | An app id can belong to one Apple team only, so a shared one would lock the other person out. |
| iPhone screens are checked with a Mac build that draws itself | Hariharan didn't want a simulator. It also needs no phone and shows no real sessions. |
| Tailscale for access from home | Encrypted, no public address and no server for us to run. Every user must install it, so a public release may need an end-to-end encrypted relay. |
| Local network access is off by default and clearly labelled | It's plain HTTP, and anyone who can prompt Claude can run commands on the Mac. |
| Phone side starts as a web page | It proves the idea without Xcode, and exercises the same API the native apps will use. |
| No third-party dependencies | Small download, low memory use, less to audit. The server uses Apple's Network framework. |
| `claude agents --json` for the session list | It's the documented way. We watch `~/.claude/sessions` only to know when to call it. |
| `claude` runs only while needed, closing after 5 quiet minutes, 6 at most | Claude processes are far heavier than our app. |
| Material 3 Expressive look, native Mac behaviour | Chandru asked for Google's latest Material design. No Material 4 was found, and Google's iOS library is in maintenance mode, so components are built in SwiftUI. |
| Design idea: an office window left lit | Four panes, one for each condition for leaving the Mac: awake, plugged in, restarts itself, reachable. It's also the icon. Lamp yellow is only for "lit", "needs you" and the main action on a screen. |
| Name: Promptaway, replacing Claudify | Anthropic's rules don't allow its names in product names. No matching US App Store app was found, and the .app and .dev domains looked unregistered on 2026-12-23. Trademarks weren't checked. |
| Mac first, then iOS, then Android | Chandru's plan. |

## Why build this when Remote Control exists
Anthropic's Remote Control already lets the Claude phone app use local sessions. Promptaway aims to be better at one list of everything on the Mac whichever account each session uses, no special start per session, an approvals inbox, and conversations that Remote Control doesn't store on Anthropic's servers. Prompts still go to Claude as usual. Happy is a similar third-party app, but its sessions are started with its own command.
