# 2026-12-24, Chandru: why the Mac's screen still lagged

## Asked for
"why video is still lagging". It has to be perfectly smooth.

## Found
- The Fold's log: the picture stopped for 5 to 6 s again and again, sound had no gaps. Same connection, so not the network. 5 s was our own timeout.
- Earlier answers blamed the Tailscale relay. That was wrong, and the notes are corrected. The Mac's own uplink measured 228 Mbit/s.
- A pretend phone that keeps the newest frame, as a decoder may, reproduced it.

## Changed
- Mac: paces by arriving, repeats the last picture until it's shown, and logs if the newest one never is. It also works with the older Android app.
- Android: sends `got`, and never skips a frame when the decoder is busy.
- The bursting test screen now rests between bursts, as a real screen does.

## What failed on the way
- The phone's `got` first went out without its time. Now a unit test covers it.

## Checks
Mac 86, Android 43, and pretend phones on 2, 8 and 48 Mbit/s, old and new style. On the Fold at 10:29 to 10:30, through the relay: median 58 fps, no stops over 2 s, no gaps in the sound. Chandru: "it's fast now".

## Next
- The picture stayed at half size for 79 of 87 seconds. Check whether the link really needs that, or the step down is too eager.
- Tailscale switches between a direct path and a relay. A direct path is still faster.
