# 2026-12-24, Hariharan: skills on the phone

## What Hariharan wants
Typing `/` on the phone shows their skills, as VS Code does.

## What changed
- Mac: `Setup` has `commands`. The bridge passes them on and follows `commands_changed`. For a session with an older bridge, the Mac app asks a short-lived Claude in the same folder, so no window needs reloading for this.
- iPhone: a list above the prompt while it starts with `/`, best match first. It also matches words inside a name, so `/pr` finds `raise-pr`. In a new session it takes the place of the projects while choosing.
- `scripts/settings.py` makes a skill in its throwaway project and runs it from the phone's side.

## Checks
Mac 73, iPhone 50, `settings.py` 19 and `shared_session.py` 37, all passed. Not run: `integration.py`, `phone_ui.py`, Android. The fallback for older bridges has no test of its own.

## Next
- Android and the phone page. `docs/API.md` has the fields, but it isn't pushed yet, like the rest of the code.
