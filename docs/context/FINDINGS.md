# Findings

Facts that took effort to learn. Checked on 2026-12-23 with Claude Code 2.1.312 unless noted.

## Claude Code
- Running it for an app: `claude -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages --permission-prompt-tool stdio`. The `stdio` value and the control messages below are what we observed. The docs we read don't describe them, so recheck after Claude Code updates.
- Permission request: `control_request` with subtype `can_use_tool`. Reply with `control_response` holding `{behavior: "allow", updatedInput}` or `{behavior: "deny", message}`.
- `AskUserQuestion` arrives the same way. Allow it with `updatedInput.answers`, a map from question text to the chosen label.
- Stop a turn: send `control_request` with subtype `interrupt`. The turn ends with an error result, which isn't a failure.
- `--resume <old> --fork-session --session-id <new>` lets us choose the copy's id.
- `claude agents --json` lists VS Code sessions too, although the docs are unclear. It takes about 0.1 s and 146 MB while it runs.
- Conversations are at `~/.claude/projects/<folder>/<session id>.jsonl`. The format is internal. One real file was 1.6 GB, and most bytes are records we don't need. Skip rows with `isMeta`, `isSidechain`, or an `origin.kind` other than `human`.
- Saved messages can reach us before the last live text for the same message, so the phone must drop late live text.
- Apps opened from Finder get a bare `PATH`. We ask the login shell for the real one.

## Policy (Anthropic's legal and compliance page)
- People may sign in to the unmodified binary with their own subscription. Third-party apps may not offer Claude login or handle credentials.
- The docs don't clearly cover an app like this. Ask in writing before a public release.
- Employers may restrict Remote Control. Get their approval before using Promptaway with work code.

## macOS
- NordVPN also uses 100.64.0.0/10, so an address in that range doesn't prove Tailscale is on. Tailscale also has an `fd7a:115c:a1e0::/48` address on the same interface. A tailnet with IPv6 switched off wouldn't be detected.
- A login item made with `SMAppService.agent` starts a second copy at once. That copy closes the first and takes over, so crash protection starts immediately.
- `KeepAlive` with `SuccessfulExit = false` restarts after a crash but respects Quit.
- An open lid doesn't stop idle sleep. We hold `PreventUserIdleSystemSleep`.
- SwiftUI apps build with Command Line Tools only. Tests and iOS need Xcode.
- SwiftPM's `Bundle.module` doesn't suit a signed app, so the build script copies `web/` into Resources.
