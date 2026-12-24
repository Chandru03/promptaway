# The bell, the recap, one window and the live agents on the iPhone (Hariharan)

**Asked for:** take over what Chandru added. "Adopt it to android" was read as the iPhone app, because Android already has it.

**What changed**
- `live-polish` is merged into `ios-app`, with seven conflicts, mostly where the closed Mac's software display and one-window mode touch the same code. Capture now follows a chosen window, then the software display, then the main one.
- **Bell and recap:** as on Android. A bell in each session this phone can prompt, a notification with counts and results, "done" in the list, and the recap card once.
- **One window:** the switch, the list and the messages as on Android. On an upright phone it's a row above the keys. Held sideways it sits among the buttons, so the keys keep their size.
- **Live agents:** a Live Activity with the same words and scenes. It needed a second target in the Xcode project (`ios/Live`).
- Sessions between two turns now count as working, so the app keeps watching them.

**Different from Android, on purpose:** the bots stand still, the Lock Screen never names a session, and everything ends when iOS takes the background time away.

**Tested:** 213 quick checks, `shared_session`, `settings`, `recap`, `integration`, `queue_and_move`, `files`, and `phone_ui` in Chromium. `ios_checks.sh` has 182 checks, now with a second server that has made-up windows. Screens as images. `display` and `closed` with the lid open.

**Next**
- Restart the Mac app so that it has the merge. It wasn't restarted, because this session was running inside it.
- On the iPhone: switch a bell on, send a prompt, lock the phone. Then one window with the real VS Code.
- **Chandru:** `make-bots.py` now also writes `ios/Shared/Bots`. Your pictures didn't change. The iPhone's became grey later that day, see the note about the black and white design.
