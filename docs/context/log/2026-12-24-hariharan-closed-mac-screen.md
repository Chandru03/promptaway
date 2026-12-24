# The screen of a closed Mac (Hariharan)

**Asked for:** see and control the Mac's screen from the phone, also with the lid closed.

**What changed**
- `PromptawayDisplay` makes a display in software. `SpareDisplay.swift` makes it the main one while a phone watches, and removes it after.
- `Hub.prepareScreen` decides when it's needed. `/api/screen` waits for it. When the lid moves, phones are disconnected and connect again to the right display. No phone app had to change.
- The Mac locks 20 s after the last phone leaves, and when the lid opens.

**Tested** with `PromptawayChecks display` and `PromptawayChecks closed`: a real display and capture, but a pretend lid and lock.

**Found out:** a display that another one copied stays until our process ends, unless the permanent arrangement is restored. See FINDINGS.

**First try with the lid really closed, 19:36: it failed.** No picture, and Face ID was accepted on the phone but unlocked nothing. Our lock turned the displays off, and nothing we may do turns them on again in a closed Mac. macOS's log showed our requests to wake them, ignored until the lid opened.
- Now the Mac locks without turning the displays off (`Away.lock`), and the guard keeps them on during a trip. If they're asleep anyway, the phone gets the reason, and no password is typed.
- Checked with the lid open: the guard's hold, `display`, `closed` and the quick checks. Not checked: the new lock itself, and everything with the lid really closed.

**Next**
- With the lid really closed: open the screen from the phone, unlock, use it, leave. Then read `/usr/bin/log show --last 1h --predicate 'subsystem == "com.promptaway.mac"'`. It says how the display came up, whether it's asleep, and whether a picture came.
