# 2026-12-24, Hariharan: skills and plan usage on the phone

## What Hariharan wants
Typing `/` on the phone shows their skills, as VS Code does. Then: `/usage` opens a window like VS Code's Account & Usage.

## What changed
- Mac: `Setup` has `commands`. The bridge passes them on and follows `commands_changed`. For a session with an older bridge, the Mac app asks a short-lived Claude in the same folder, so no window needs reloading for this.
- iPhone: a list above the prompt while it starts with `/`, best match first. It also matches words inside a name, so `/pr` finds `raise-pr`. In a new session it takes the place of the projects while choosing.
- `scripts/settings.py` makes a skill in its throwaway project and runs it from the phone's side.

- Usage: `Usage.swift` on both sides, and `GET /api/usage`. The phone asks twice: the limits first, then what used them.
- The skill list now also opens for a `/` later in the text, as in VS Code.

## Checks
Mac 78, iPhone 53, `settings.py` 22, `shared_session.py` 37 and `integration.py` 36, all passed. Not run: `phone_ui.py`, Android. The fallbacks for sessions with an older bridge have no test of their own.

## Old messages at the end of a chat
Hariharan's screenshot showed messages from hours ago under the newest one. The conversation file was in order. On reconnecting, a phone loads the latest 80 messages, and older ones it still had were taken for new ones. Now they stay above, and after a gap of more than 80 they're dropped. Three new checks failed before the fix and pass now (iPhone 56). `phone_ui.py` couldn't run, because Playwright's browser isn't installed on this Mac. The page's reload code was run by itself instead.

## Next
- Android and the phone page. `docs/API.md` has the fields. All the code is on `ios-app` now.
