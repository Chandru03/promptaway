# 2026-12-24, Chandru: one window instead of the whole screen, and livelier bots

## Asked for
- One-window mode: buttons for VS Code and Chrome, a neat list when an app has several windows, and only the chosen window on the phone. Hoped-for result: less lag and a sharper picture. Spotify and other apps were considered and dropped.
- The live notification "clean" and "polished", with an animation that depends on the number of agents, "fun and playful".
- Two agents, one for each. They worked in two git worktrees. The iPhone app stays untouched.

## Changed
- Mac: `OneWindow.swift` (the rules), `MacDesktop.swift` (real windows), `TestDesktop.swift` (made-up ones, `PROMPTAWAY_SCREEN_TEST=windows`). `ScreenShare` can point at one app and a part of the display. Taps and keys go through a check that they land in the window.
- Android: `Windows.kt`, and a Screen, VS Code, Chrome switch in the deck.
- Live notification: one drawn scene for each situation instead of up to three pictures side by side, errors no longer called "finished", a yellow chip when someone needs you.

## Checked
- On the combined code: 170 Mac checks, 52 Android tests, the release build, and all six live session suites.
- One-window mode on the emulator, against made-up windows only.
- The notification in frames that copy One UI's sizes, on the emulator. On the locked Fold only the sizes of the "three working" scene were measured.

## Not checked
- Real VS Code and Chrome windows: listing, resizing, putting back, menus, taps, other desktops.
- Either feature on the Fold. Wireless debugging was off. Nothing was installed.

## Next
Install both apps together, then go through the lists above on the Fold.
