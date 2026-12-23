# Decisions

Newest first. Edit an entry if it changes, and say why.

| Decision | Why |
|---|---|
| Continue editor sessions in a copy (`--resume <id> --fork-session`) | No general supported way was found to prompt a session that's open elsewhere, and two processes writing one conversation can lose messages. |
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
