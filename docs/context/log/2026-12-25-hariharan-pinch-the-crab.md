# Pinch the crab: island, Lock Screen and widgets on the iPhone

**Asked:** remove what the Dynamic Island showed, and let the Claude crab run around it with a laptop while Claude works. With several agents one runs behind the other, they crash, one cries, the other dashes off, and all run again. More scenes like this, 4 to 5 animations, and a widget. Later: screenshots on the phone.

**Done**
- Our own crab instead of Claude's mascot, drawn by `scripts/make-crabs.py`. Eight scenes, plus one for the smallest island.
- `Film.swift` plays them where iOS allows only a running time. Widgets: small (two floors), medium, Lock Screen.
- `Around.swift` and `Lap.swift`: inside the app they run around the outside of the island.
- The still bots for the iPhone are gone, and `make-bots.py` is as Chandru had it. Android is unchanged.
- Installed on Hariharan's iPhone. Labelled previews with made-up sessions went to their iCloud Drive.

**Learned and failed first:** see FINDINGS, iOS. The films stayed blank until the ligature left out the colon. The app group couldn't be signed, so the widgets read a keychain entry.

**Then:** Hariharan sent a screenshot of iOS's own entry (icon and "!") and asked to remove it entirely and keep the crabs. So the app no longer asks for extra time, the crabs stay after it's paused, and alerts come only in the first half minute.

**Then:** a "?" on the crab's head instead of a sign with "!", also around the island inside the app, and a list of the sessions on a long press.

**Open:** nobody has confirmed the crabs in the real island yet. Android and the web page don't have the crab.
