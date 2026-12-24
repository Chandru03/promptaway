# 2026-12-24, Chandru: Opus 5.6 in new sessions

## Asked for
"when I start a new session from phone app opus 5.6 is not showing. fix this"

## Changed
- `ClaudeCLI` ranks every copy of Claude Code by version, including those inside the extensions of VS Code, VS Code Insiders, Cursor and Windsurf, and uses the newest that can list sessions. It looks again when copies change, and skips one that's gone. Only VS Code was tested.
- This also covers sessions reopened from the phone or moved to it.

## Checks
Mac 94, `settings.py` 22 and two more for Opus 5.6 in a new session, `queue_and_move.py` 22, `shared_session.py` 37, all passed. A prompt was answered by Haiku in that session, and Opus 5.6 was chosen but not prompted.

## Next
Chandru to start one from the phone.
