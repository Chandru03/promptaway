# Away mode and Mac health (Hariharan)

**Asked for, in two steps**
1. Claude should keep working, and stay reachable, with the lid closed and no charger.
2. Not every time the lid closes, only when started from the app. Then the Mac should also save power, join the iPhone's hotspot, and tell the phone "Wi-Fi is connected, you can close your Mac". Show processor, memory and heat, and warn when they get too high, so Hariharan can decide what to stop.

**What changed**
- Mac: `Lid.swift` (macOS's lid switch and its guard `PromptawayLid`), `Away.swift` (a trip: lid, Low Power Mode, hotspot, lock, notices), `Health.swift` (measuring and when to warn). In the window: Away mode under "Before you leave", and a "Mac health" page.
- iPhone: `Mac.swift`, a row on the home screen that opens away mode and health, and notifications, also while the app is in front.
- API: `/api/away`, `/api/health`, and `away`, `notices`, `battery`, `lidClosed` in the state.

**The bug on the first real trip:** Hariharan went shopping, and after 21 minutes the phone couldn't reach the Mac. A notification had put it to sleep, see FINDINGS. Fixed with `SleepDisabled` and one approval (`PowerPermission.swift`).

**Tested**
- PromptawayChecks (123), `ios_checks.sh` (124, with a pretend trip against the real server), and the session tests, also `queue_and_move.py`. Screens checked as images.
- macOS's log showed the lid switch on at start, still on after a crash, and off 30 s after quitting. With the lid really closed and the charger in, the Mac kept working.
- After the approval, a short real trip on battery at 19:00: `sure true`, hotspot joined after 7 s, locked 9 s after closing, awake for about 40 s closed. Afterwards `SleepDisabled` and Low Power Mode were both off again.

**Failed or found out**
- Apple's private ways for Low Power Mode and Instant Hotspot aren't for other apps. See FINDINGS.
- The Mac stayed unlocked with its lid closed. Away mode now locks it.
- A search through all menu bar items also showed a clipboard manager's history. Read only the Wi-Fi menu.

**Next**
- A longer trip, with a notification arriving while the lid is closed. Check that Low Power Mode is on during it, and that the phone's notifications arrive.
- **Chandru:** Android got only the line about the battery and lid, not built here. Away mode and health need `docs/API.md`.
