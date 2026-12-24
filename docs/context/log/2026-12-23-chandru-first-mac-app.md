# 2026-12-23, Chandru: idea to first working Mac app

## What Chandru wants
Use Claude Code from a phone when away from the MacBook. The main case: leave the MacBook at the office with the lid open, go home, and calmly carry on with any session. The Mac app must sit in the menu bar, run in the background, feel like a finished product with small animations, and be very light on memory and CPU. The connection must be very reliable. The lid having to stay open is accepted.

## How we got here
1. Created the private repo as `claudify`, later renamed `promptaway`.
2. Found that Anthropic's Remote Control covers much of the idea. Chandru's concerns were turning it on per session, and switching between work and personal accounts. There's a setting that turns it on for all sessions, and the Claude phone app reportedly supports several accounts now. We went ahead for the reasons in DECISIONS.md.
3. Tested the riskiest parts first with throwaway sessions: copying a session, permission requests, questions and stopping.
4. Built the engine, phone page and Mac app.

## Bugs the tests caught
- A request with an empty `Host` header crashed the server.
- Live updates never arrived if messages loaded before the live connection opened. Following now starts with the connection, and the phone loads messages after it.
- Prompts were refused for a moment after a restart. The server now opens only once Claude can be started. Refused prompts stay on the phone with a Try again button.
- ExpressVPN was mistaken for Tailscale, so the app said it was safe to leave when it wasn't.
- The end of a reply sometimes showed twice.

## Next
See STATUS.md. Hariharan is joining and will work on the Mac, iOS and Android apps.
