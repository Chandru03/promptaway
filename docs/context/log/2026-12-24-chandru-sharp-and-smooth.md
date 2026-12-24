# 2026-12-24, Chandru: a sharp picture that stays smooth

## Asked for
Sharper text on the Mac's screen, if possible, without losing the smoothness. Chandru let Claude use the Fold to test.

## Changed
- Full size at rest, smaller only while a lot moves on a slow link. The Mac scales the picture itself and keeps one encoder for each size.
- The Mac measures what the link carries from how long larger frames take.
- Pauses no longer make huge frames.
- **Fixed a freeze of the whole Mac app** (a deadlock with the video encoder). The version installed at 10:21 had it too.
- Android's decoder changes size without a restart.

## What failed on the way
- Simply keeping full size: 6 fps and gaps in the sound at the relay's speed. A new test screen (`PROMPTAWAY_SCREEN_TEST=apps`, a window of text that opens and scrolls) showed it before it was installed.
- Switching back to full size while things still moved cost about 100 KB each time.

## Checks
Mac 90, Android 43, phone page, sound. Pretend phones on 0.8, 3.3, 8 and 48 Mbit/s: about 50 fps while moving at 3.3 and above after the first window, sharp again about 0.8 s after movement ends. On 0.8 Mbit/s the sound still has gaps. On the Fold: see STATUS.md. Not yet judged by Chandru.
