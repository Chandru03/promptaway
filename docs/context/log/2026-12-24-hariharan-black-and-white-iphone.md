# A black and white design for the iPhone app (Hariharan)

**Asked for:** redesign the app with the three design skills installed that day (Hallmark, Hairline, Unslop), "in the ios mobile first", with "a good black and white design modern intuitive".

**How the skills were used:** all three are made for web pages, so their rules were applied by hand. Unslop for the list of what to fix and the passes, Hallmark for its rules on app screens, Hairline for the line drawing. Nothing of theirs is in the app.

**What was wrong before:** every row and button was a filled grey-blue card, three colours carried meaning, the Mac's screen was hidden in a menu, and the model's name was cut off while Claude worked. Texts and spacing were already fine, so the words stayed, except a few small ones.

**What changed (iPhone only)**
- One solid block for what needs you. Everything else is ink on paper with thin lines. Dark mode is true black.
- The four panes of the icon are the status mark, the header mark and the picture on the drawn Mac.
- A bar at the bottom with Screen, Away and New session.
- The session that needs you says what Claude wants, for example "asks to run a command". Never the command itself.
- Failed steps have a sign, and steps have a small arrow that says they open.
- Prompts that haven't reached Claude are dashed outlines.
- Meters are grey, and black with a sign only when nearly full.
- `Figure.swift` draws the Mac. While pairing, the lid follows a finger.
- The Mac's keyboard is black and its keys light up white. The app icon, Lock Screen card and bots are black, white and grey.
- No bouncing: one curve for all movement.
- `ios_screens.sh` also draws a small iPhone, the empty list and the new session sheet.

**Tested:** 61 screens as images, and `ios_checks.sh` (182). The Release build is signed.

**Not tested:** on a real iPhone, large text sizes, VoiceOver.

**Next**
- See it on the phone, then decide about Android, the Mac app and the phone page.
- **Chandru:** `Theme` on the iPhone has fewer names now (surface, low, high, ink, soft, line). `make-bots.py` makes the iPhone's bots grey, and yours are unchanged.
