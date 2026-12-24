# 2026-12-24, Chandru: Opus 5.6 in new sessions

## Asked for
"when I start a new session from phone app opus 5.6 is not showing. fix this"

## Changed
- `ClaudeCLI` ranks every copy of Claude Code by version, including those inside the extensions of VS Code, VS Code Insiders, Cursor and Windsurf, and uses the newest that can list sessions. It looks again when copies change, and skips one that's gone. Only VS Code was tested.
- This also covers sessions reopened from the phone or moved to it.

## Checks
Mac 94, `settings.py` 22 and two more for Opus 5.6 in a new session, `queue_and_move.py` 22, `shared_session.py` 37, all passed. A prompt was answered by Haiku in that session, and Opus 5.6 was chosen but not prompted.

## Later: the terminal's copy updated
Chandru asked for it, so `claude update` took it from 2.1.312 to 2.1.358. Automatic updates stay off. Promptaway switched to it by itself. `queue_and_move.py` 22 and `shared_session.py` 37 passed. `settings.py` missed one check ("sees it finish") while three suites ran at once. That check passed alone on both 2.1.358 and 2.1.357, with the same events.

## Next
Chandru to start one from the phone.
