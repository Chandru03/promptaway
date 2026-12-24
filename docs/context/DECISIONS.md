# Decisions

Newest first. Edit an entry if it changes, and say why.

| Decision | Why |
|---|---|
| Unlocking: the password stays on the phone behind the fingerprint, and the Mac types it only at its lock screen | Chandru asked for Nimvo's Face ID unlock on Android. The key needs a strong fingerprint or the phone's PIN every time and dies when fingerprints change. The Mac refuses unless the screen is locked, and the route works only through Tailscale, never the plain local network. After a restart someone still signs in at the Mac. |
| The Mac's sound as Opus on the screen's connection, never paced or dropped, with a buffer on the phone that adapts | Chandru asked for sound while sharing. Opus is low latency and macOS encodes it. At first late pieces were dropped to keep sound with the picture, but on the Fold it crackled. Chandru wants it as smooth as Spotify. So the phone waits about 100 ms before playing, waits longer by itself after a gap (up to 400 ms), shrinks the wait again when calm, fades instead of clicking, and skips ahead only when more than a quarter second behind. |
| The Mac's screen comes as H.264 on one plain socket, and taps and keys go back on it | One connection, so input never waits behind another request. TCP over Tailscale. The phone confirms each frame shown, and the Mac sends a new one only while few are on their way, so latency stays near the round trip instead of growing in queues. |
| The deck under the Mac's screen is always dark, with keys that light lamp-yellow when pressed | Chandru asked for Nimvo-like controls that look amazing. The lit key echoes the icon's window panes. |
| Google Sans everywhere, with a fixed-width font for code | Chandru asked for it. It's under the Open Font License. `scripts/make-font.py` trims it from 5 MB to 318 KB (Latin, Greek, Cyrillic, Vietnamese), and other scripts use the system font. The trimmed file is named "Promptaway Sans" inside, because Google Sans is a trademark and this is a modified version. |
| Android stays connected in the background only while Claude is working or waiting for an answer | Chandru wants a notification when Claude asks something, and low battery use. A foreground service (`Watch.kt`) starts when the app is left and ends 20 s after the last agent is done. Work started at the Mac while the app is closed won't notify. |
| Notifications never contain the question or command, and have no Allow button | Android shows contents on a locked screen unless the owner turned that off, and an app can't force it. Approvals must show the full request, which a notification can't. |
| A shared session stays promptable while its connection is being repaired, and prompts wait up to 10 seconds | Chandru saw sessions turn read-only at random and called it a reliability bug. Only a session that can't be joined for 10 seconds says so. |
| The Mac writes the reason a session can't be prompted (`note`) | The phones guessed "started before VS Code was connected", which was often wrong. One wording for every app. |
| The phone lists sessions closed in the last two weeks and continues them, same id | VS Code may be closed while the Mac is at the office. The Mac asks `claude agents` again just before opening one, and lets go of it when someone opens it in an editor, so two processes don't share a conversation. Sessions run by scripts (`sdk` entry points) are left out. |
| The Android session list can be hidden on the wide screen, and stays that way | Chandru asked for it. A dot on the button shows when a hidden session needs an answer. Half open like a book, both panes always show. |
| Share VS Code's own session through a bridge (`claudeCode.claudeProcessWrapper`) | Chandru tested copies and rejected them: phone and Mac must always be in step. VS Code's documented setting starts Claude Code through our small bridge, so both sides use one process. Replaces "continue in a copy". |
| A session we can't join can be moved to the phone. Phones no longer offer copies | Chandru: "if my mac was in office what would i do". A reload needs someone at the Mac. On request the Mac closes the old process (SIGINT, so VS Code shows no error; Chandru found the error alarming), then continues the same conversation, so there's never a second one. It works for terminals too. The API can still make a copy. |
| Promptaway holds waiting prompts, not Claude | They can be seen, removed, and survive a restart. Stop, or a turn that ends in an error, holds the queue until the person decides. |
| Sending again with nothing typed pushes the first waiting prompt through | It's how Chandru already works in Claude Code. |
| Connecting VS Code is a button, never automatic | It changes a file that belongs to the user, and Claude Code can't read open tabs or terminal output while it's on. |
| VS Code points at a script in Application Support, not into the app | Deleting or moving Promptaway must never break Claude Code. The script then runs `claude` directly. |
| The bridge accepts only the Promptaway app beside it | Otherwise a command Claude runs could join and approve its own requests. |
| Android: Compose, Material 3, `HttpURLConnection`, no networking library | Small and quick to start. |
| Android scans the code itself with CameraX and ZXing | The camera app opened the browser instead of the app. This is the exception to "no third-party dependencies", and adds about 1 MB. |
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
