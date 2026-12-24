# 2026-12-24, Hariharan: the Mac's screen on the iPhone

## What Hariharan wants
Push our work, take over Chandru's changes, bring them to the iPhone, test everything once, and install over Wi-Fi while away from the Mac.

## What changed
- iPhone: "Show Mac screen" in the main menu, with keyboard, trackpad, typing, voice typing, sound and unlocking. The pure parts and their tests are ports of Android's `Remote.kt` and `LogicTest.kt`.
- New files: `Remote.swift`, `Player.swift`, `Screen.swift`, `Deck.swift`, `Speech.swift`, `Vault.swift`.
- No change to the Mac app or Android. Hariharan's Mac app was rebuilt from this branch.
- `ios_checks.sh` now also runs the Mac's screen end to end. `ios_live.sh` is new.

## What failed
- The picture crawled at first: setting up sound blocked its queue for 2 s.
- `queue_and_move.py` failed in 3 of 6 runs. Two were Claude watching a background command, once the test didn't wait for a new session to be ready. The test now does both properly. The app was right.
- The first test on the real iPhone was cut short, because Hariharan was using the phone. They then asked for it, and it ran twice: 60 frames a second, sound playing, and all input arriving. It showed that some key symbols were drawn tiny, which is fixed.

## For Chandru
- Android's screen connection gives up after 15 s without data (`soTimeout`). A still Mac with sound off may send nothing that long.

## Next
- On Hariharan's Mac: allow Screen & System Audio Recording and Accessibility, then try everything under "Not tested yet".
