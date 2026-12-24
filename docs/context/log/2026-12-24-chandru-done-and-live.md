# 2026-12-24, Chandru: told when it's done, and agents in the status bar

## Asked for
- Feature ideas, short and thoughtful. Of the six suggested, Chandru picked "Tell me when it's done".
- Running agents "in live activity in an intuitive manner" on a Z Fold 8 with One UI 9.
- "No you don't change iOS app". So only the Mac and Android changed.

The other ideas: review changes with comments on lines, photos in prompts, sending a prompt when the plan's limit resets, a preview of a local web page, and allowing similar requests for one session. Suggested order: the first two.

## Changed
- Mac: `Recap.swift` (when a run is over, and what it did), `GET /api/sessions/<id>/recap`, and `workingSince`, `finishedAt` and `outcome` for each session, also in the quiet stream.
- Android: a bell in the session's header, a notification and a recap card when it's done, "done" in the session list, and a Live Update in place of the old "Connected while Claude works" notification (`Live` in `Watch.kt`).
- `scripts/recap.py` tests the Mac's side live.

## Learned the hard way
- The first recap missed files, because Promptaway joined the session after Claude had begun. It now goes back to the prompt.
- Conversation items flatten line breaks, so `npm test` followed by another line looked like a pass. The recap uses the original command.
- `settings.py` failed often, also before this change: its agent sometimes needed permission and nobody answered. Fixed in the test. `integration.py` hung in its cleanup, also before this change. Fixed too.

## Not done
- At first nothing was installed on the Fold, which wasn't connected. See below.

## On the Fold, 13:24 to 13:32
Chandru connected the Fold and asked to install and test. The Mac app and the Android app were both installed, and the pairing survived.
- With a throwaway session from a stand-in editor, the live notification started when the app was left, and Android gave it `PROMOTED_ONGOING`.
- One UI ignored it: an empty chip list in its log, no Now Bar entry on the lock screen, only our icon in the status bar.
- The first try, about a minute after the Mac app was restarted, showed no notification although a session was working. That session had been run by the Mac app that was restarted. The cause wasn't confirmed.
- Then Tailscale was found stopped on the Mac, and the office Wi-Fi keeps the two devices apart, so testing ended there. "Needs you", the shade, the bell and the recap weren't seen on the Fold.
- `Watch.kt` now also sets `android.ongoingActivityNoti.automation`. Built, unit tests passed, not installed.

## On the Fold, 13:59 to 14:35
Tailscale was back. With `automation` set, the chip, card and Now Bar appeared, but Chandru saw "Gemini Intelligence" and asked why, and for cute animated bots that show how many agents work, polished like a final product. Later screenshots from Chandru showed text drawn across the bots in the Now Bar, twice.
- Read One UI's own code to find the causes. They're in FINDINGS.
- Added `LiveView.kt`, `live_stage.xml`, `live_chip.xml`, `scripts/make-bots.py` and its pictures, and `LivePreview` for the debug build. 49 unit tests pass.
- First tries that failed: a whole card of our own (removed by the phone), a Now Bar view of our own (text on top), standard and Samsung style together (ours ignored).
- Test captures twice caught what Chandru was doing on the phone. They were deleted, and after that only the notification panel or a locked phone was captured.
- Both apps are installed on the Fold. "Promptaway test" can be removed when this is finished.

## Next
Chandru decides about the developer switch for all apps, which removes Gemini's logo and glow. Then check that state, and the rest of the list in STATUS.
