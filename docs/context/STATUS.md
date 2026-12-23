# Status

Updated 2026-12-23. Version 0.1.0, first working Mac app.

## Works and was tested
- Menu bar app, main window, login item, and restart after a crash (back about 9 s after a forced kill)
- Lists every open Claude Code session, including ones in VS Code
- Phone page: pair, read, prompt, approve, deny, answer questions, stop, start a session
- Prompts written while the Mac is unreachable are saved and sent once when it returns
- Idle cost with the window closed: 19 MB of memory, about 0.01 s of CPU in 35 s. This excludes the short `claude agents --json` calls, about 0.1 s of CPU each, at most every 12 s when no phone is connected.

## Not tested yet
- A real phone, and a real Tailscale connection. Testing used mobile WebKit on the same Mac.
- Long unattended runs, such as overnight in an office
- Behaviour after real sleep and wake, or a Wi-Fi change
- Continuing a very large conversation from the phone
- Other people's Macs. The app is signed with a development certificate and isn't notarised.

## Known limits
- Prompting a session that's open in an editor continues in a copy. The original doesn't change.
- Permission requests in an editor session can only be answered on the Mac.
- Copies and new sessions use the Mac's default Claude login.
- No push notifications. They need the native app, or HTTPS for the web page.
- After a full restart, someone must log in to the Mac.
- "Allow for this session" isn't offered. Each request is allowed once.

## Next
1. Install Tailscale on a Mac and phone, then use the app from another network for a few days.
2. Decide whether continuing in a copy feels right. It's the main product risk.
3. Install Xcode and start the iOS app on the API in `docs/API.md`.
4. Add push notifications for "Claude needs you".

## Open questions
- Will this be released publicly? That decides on a relay instead of Tailscale, notarisation, and asking Anthropic in writing whether this kind of app is allowed.
