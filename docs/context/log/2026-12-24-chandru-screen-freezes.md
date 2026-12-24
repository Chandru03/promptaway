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
Mac 86, Android 43, and pretend phones on 2, 8 and 48 Mbit/s, old and new style. Not yet seen by Chandru on the Fold.

## Next
- Read the Fold's log after real use. If it still lags, look at the decoder and the time to the screen next.
- Tailscale switches between a direct path and a relay. A direct path is still faster.
