# 2026-12-24, Chandru: the iPhone app's features on Android

## Asked for
Pull the latest, look at the iOS app's extra features, and implement them exactly the same in the Android app.

## Changed
- Merged `ios-app` into `android-app` (94bd2c7). Four files conflicted, all two additions in one place, and both sides were kept. The Mac code now has Hariharan's `Setup`, `Usage`, the bridge changes and our screen, sound and unlock work together. 86 Mac checks pass.
- Android, following the iPhone app screen by screen:
  - Chips under the prompt for agents, mode, and model with effort. Each opens a sheet like iOS's: modes (never bypass), models with older ones behind a button, effort as segments, agents working now, finished, and a list to ask one by name (`@agent-<id>`). Full labels when they fit, short ones that scroll otherwise.
  - The `/` list above the prompt, best match first, also for a `/` later in the text. In a new session it takes the place of the projects.
  - `/usage`, `/cost` and `/stats` open the Plan usage window and are never sent. Plan usage is also in the main menu. The limits come first, then what used them.
  - A new session can be set up before it starts (`GET /api/setup`), and its choices travel with the prompt, also when it waits offline.
  - The session list says how many agents are working.
  - Hariharan's fix for old messages showing below the newest one, in `Conversation.loaded`, with his three checks.
- New: `SetupUi.kt`, two icons (`agents`, `down`). 18 new unit tests port the iPhone checks. 42 pass.

## Learned
- After choosing a skill or an agent, typing went into the middle of the prompt, because a `BasicTextField` with a `String` keeps its cursor. The emulator test sent "/usagear" to its throwaway session that way. Fixed with a `TextFieldValue`.
- The chips row was centred in its space until the layout reported the full width it was given.

## Checks
- Android: 42 unit tests, and 21 steps on the emulator against a stand-in editor's throwaway session (`ui_setup.py` in the scratchpad), all passed.
- Mac: 86 checks, `settings.py` 22, `queue_and_move.py`, `shared_session.py` and `phone_ui.py`, all passed on the merged code.
- Installed on the Mac and on the Fold. Not yet used there by Chandru.

## Next
- Try the new chips, the `/` list and Plan usage on the Fold.
- The phone page still lacks these features.
