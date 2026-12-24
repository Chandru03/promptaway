# Phone API

Served by the Mac at `http://<address>:4587`. The web page uses it now, and the iOS and Android apps will use the same routes. The code is in `Sources/PromptawayCore/API.swift`.

## Rules
- Send `Content-Type: application/json` with every POST.
- Errors look like `{"error": "text to show the person"}`.
- `401` means the phone isn't paired, or was removed.
- Times are seconds since 1970, except `time` on messages, which is ISO 8601.

## Pairing
The Mac's QR code holds `http://<address>:4587/pair#pair=<code>`. A code works once and expires after five minutes.

`POST /api/pair` with `{"code", "name", "wantsToken": true}` returns `{"ok": true, "token"}`. Native apps keep the token in the Keychain or Keystore and send `Authorization: Bearer <token>`. Browsers get a cookie instead.

## Routes
| Route | Body | Returns |
|---|---|---|
| `GET /api/state` | | The state object below |
| `GET /api/events?session=<id>` | | Server-sent events. `session` is optional. |
| `GET /api/events?quiet=1` | | For a phone whose app is closed. See Events. |
| `GET /api/screen?width=<px>&acks=2&audio=1&windows=1` | | The Mac's screen, or one window, as H.264, with taps and keys sent back on the same connection. See below. |
| `GET /api/health` | | How hard the Mac works: `cpu`, `memory` and `temperature` (percent and °C), `memoryUsed`, `memoryTotal`, `swap` (bytes), `pressure` (1, 2 or 4 from macOS), `heat` (0 to 3), `peakCpu`, `peakMemory`, `peakTemperature`, and `busiest[]` and `largest[]` with `name`, `cpu`, `memory`. Ask every few seconds, only while it's on screen. |
| `POST /api/away` | `{"on"}` | `{"ok": true}` at once. The connection then drops while the Mac changes networks. Ending it with the lid closed puts the Mac to sleep, so ask first. |
| `POST /api/unlock` | `{"password"}` | `{"ok": true}`. Types the password at the Mac's lock screen and presses Return. Only through Tailscale or from the Mac itself, only while the screen is locked (`409` otherwise, and also when a closed Mac's displays are asleep, with a message to show), at most 5 times a minute. Never stored. |
| `GET /api/sessions/<id>/messages` | | `{"items": [...]}`, the most recent 80 |
| `GET /api/sessions/<id>/recap` | | `{"recap"}`: what the last finished run did. `409` while it works, or if the Mac app didn't see it finish. See Recap. |
| `POST /api/sessions` | `{"id", "folder", "text", "model"?, "effort"?, "mode"?}` | `{"session"}`. `folder` must be a `path` from the state. |
| `GET /api/setup?folder=<path>` | | `{"setup"}`: what a new session there would start with |
| `GET /api/usage?session=<id>&details=1` | | `{"usage"}`: how much of the plan is used. Both parts are optional. Without `session` it's for the Mac's own login. Ask without `details` first: that takes under a second, and with it several. |
| `POST /api/sessions/<id>/setup` | `{"model"?, "effort"?, "mode"?}` | `{"setup"}` after the change. Works while Claude is working, and for a session that isn't running. `400` or `409` with a reason if it can't be done. |
| `POST /api/files/<uuid>?name=<file name>` | the file itself, as `application/octet-stream`, up to 20 MB | `{"file": {"id", "name", "kind", "size", "large"}}`. Only through Tailscale (`403` otherwise). The phone chooses the id, and sending it again changes nothing. `kind` is `photo` (JPEG, PNG, GIF, WebP, up to 3.75 MB and 8000 pixels), `pdf` or `text`. `415` with a reason for anything else. |
| `POST /api/sessions/<id>/prompt` | `{"id", "text", "files"?, "copy"?}` | `{"session"}`. `409` if `promptMode` is `copy` and `copy` isn't `true`. With it, the prompt starts a copy and the **new id** is returned. While Claude works, the prompt joins `queue` instead. |
| `POST /api/sessions/<id>/stop` | `{}` | `{"ok": true}`. Also holds waiting prompts |
| `POST /api/sessions/<id>/move` | `{"now"?}` | `{"ok": true}`. Closes the session where it's open, then prompts work here. While Claude works it waits for the turn to end, unless `now` is `true` |
| `POST /api/sessions/<id>/queue/<prompt id>/now` | `{}` | `{"ok": true}`. Interrupts the turn and sends this prompt first |
| `POST /api/sessions/<id>/queue/<prompt id>/remove` | `{}` | `{"ok": true}` |
| `POST /api/sessions/<id>/background` | `{}` | `{"ok": true}`. Moves running commands to the background |
| `POST /api/approvals/<id>` | `{"allow", "answers"?, "note"?}` | `{"ok": true}`. `409` if already answered. |

`id` in a prompt body is a random string of 8 to 64 characters made by the phone. Reuse it when retrying, and the Mac won't run the prompt twice. The Mac remembers the last 200.

## State
- `macName`
- `editorConnected`: VS Code shares the sessions it starts
- `locked`: the Mac's screen is locked
- `readiness`: `awake`, `power`, `restart`, `reachable`, and `lid`: closing the Mac's lid won't stop anything
- `battery`: percent. Missing on a Mac without one
- `away`: `on`, `ready`, and `steps[]` with `id`, `state` (`doing`, `done`, `failed`, `setup`), `title`, `text`. Show the words as they are
- `notices[]`: `id`, `kind`, `title`, `text`, `at`. Notify once per `id`, also in a quiet stream. Stay connected in the background while `away.on`
- `files`: this Mac takes files. Older ones don't have it, so ask the person to update
- `lidClosed`: the lid is closed. `/api/screen` then shows a display made of software, which can take about 4 s to start. It answers 409 with a reason to show if away mode is off or not approved. When the lid moves, the Mac ends the connection, and the phone should connect again
- `sessions[]`: `id`, `title`, `project`, `path`, `status`, `promptMode`, `startedFromPhone`, `updatedAt`, `error`, `closed`, `note`, `needsReload`, `agents`, `move`, `queue[]`, `canBackground`, `workingSince`, `finishedAt`, `outcome`
  - `workingSince`: only while something is left to do: a turn, an agent, or a prompt that will be sent by itself. It stays set between a turn and the next waiting prompt, so use it rather than `status` to tell whether a session is done.
  - `finishedAt`: when all of that was over. Only one of the two is present. Remember the last value you told the person about, and a larger one is news, also after a lost connection.
  - `outcome`: `done`, `failed` or `stopped`. Missing if the Mac can't tell.
  - `agents`: how many agents are working in it right now
  - `closed`: not running on the Mac. A prompt opens the same conversation again, with the same id.
  - `note`: why this session can't be prompted, written for the person. Show it as it is when `promptMode` is `copy` or `blocked`, and don't guess a reason.
  - `move`: only for a session that can't be prompted yet. `ready` (idle, can move at once), `busy` (mid-turn: offer to wait, or to stop it), `pending` (moves when the turn ends, and prompts wait)
  - `queue[]`: `id`, `text`, `held`, `files[]` (`name`, …). Prompts waiting on the Mac for Claude to finish. `held` says why one isn't sent by itself any more. Show it, with Send now and Remove.
  - `canBackground`: a command is running that can move to the background
  - `needsReload`: reloading its VS Code window would connect it
  - `status`: `needsYou`, `working`, `waitingAtMac`, `idle`
  - `promptMode`: `direct` (prompts go into this very session, also when VS Code has it open), `copy` (not connected: show no text field, and offer what `move` says), `blocked` (not connected, and busy on the Mac)
- `approvals[]`: `id`, `sessionId`, `sessionTitle`, `project`, `tool`, `summary`, `detail`, `questions`, `createdAt`
  - With `questions`, send `answers` as a map from question text to answer.

## Events
Each event is JSON with a `type`:
- `state`: the full state, sent on connecting and after every change
- `items`: new messages for the open session. Ignore ids you already have.
- `draft`: live text for the open session. `reset` starts a new piece. Drop the draft when an `assistant` item arrives, and ignore more text until the next `reset`.
- `setup`: the open session's settings, sent on connecting and after every change, also one made in VS Code
- `agents`: the open session's agents, as a full list each time
- `ping`: every 15 seconds. Reconnect if nothing arrives for 35 seconds.

With `quiet=1` only `state` comes, and only when an agent starts, stops or needs someone. Closed sessions, times, paths, prompt texts and the text of requests are left out, so use it for notifications and never to show a request. The ping comes every 2 minutes: reconnect after 150 quiet seconds. It causes no extra work on the Mac.

Open the event stream first and load messages after its first event. That way nothing is missed.

## The Mac's screen
`GET /api/screen` needs the person's permission on the Mac: Screen Recording to see, Accessibility to control. Without it the answer is `403` with what to do, or a notice in the stream. Use a plain socket: the phone keeps writing after the answer starts.
- **Down:** frames, each a 4-byte length, 1 byte flags (1 key frame, 2 notice as JSON), 8-byte capture time in ms, 2-byte width and height, then H.264 in Annex B. Key frames carry SPS and PPS. Big-endian.
- **Sound:** with `audio=1`, flags 4 carry one Opus packet each, 20 ms of 48 kHz stereo at 128 kbit/s, using the standard 312 samples of delay. Send `{"t":"audio","on":false}` to stop it. The Mac doesn't drop sound to make room for video, so a player should buffer about 100 ms to ride out the network, as Android's `SoundBuffer` does.
- **Up:** one line of JSON per action, as described in `Sources/PromptawayCore/InputControl.swift`. With `acks=2`, send `{"t":"got","c":<capture time>}` as soon as a frame arrives and `{"t":"ack","c":<capture time>}` when it's shown. The Mac sends a new frame only while few are on their way, and repeats the last picture until it's shown. `acks=1` is for older apps that only send `ack`. Never skip a frame: each builds on the one before. The size can change with any key frame: on a slow link frames are smaller while a lot moves.

### One window
VS Code or Chrome alone, given the shape of the phone's picture so its text is large. Add `windows=1` to the request. A Mac app that can do it answers right after connecting. If it says nothing about `apps`, it's an older one: offer no choice, and send none of this.
- **Down,** as JSON with flags 2, any of these together:
  - `apps[]`: `id`, `name`, `windows[]` and `note` (why there are none). Windows have `id`, `title`, `detail` and `state`, which says why one can't be seen on the Mac right now, such as `Minimised`. It can still be chosen.
  - `view`: what the picture shows. `window` 0 is the whole screen. Otherwise also `app`, `title`, `detail`, and `problem` when the window can't be seen any more. Show the problem as it is, in place of the picture. With `again`, sending `show` for the same window may bring it back.
  - `notice`: a sentence for the person, for example when a window couldn't be shown. Nothing changed then, unless `view` says so.
- **Up:**
  - `{"t":"windows"}` asks for `apps` again. Do it when the person taps an app. With one window, show it straight away.
  - `{"t":"show","window":<id>,"w":<width>,"h":<height>,"px":<pixels>}` shows one. `w` and `h` are the room for the picture in the phone's own points, and `px` is its width in pixels. Send it again when that room changes, such as after folding, but not when the phone's keyboard opens. `{"t":"show","window":0}` goes back to the whole screen.

Taps count from 0 to 1 across the picture, whatever it shows. All phones that watch share one picture, and the newest choice counts. The Mac puts the window back as it was on `show` 0, when another is chosen, and 4 seconds after the phone is gone, so ask for the window again after reconnecting. While one window shows, only its app is heard. Titles can be private: show them, but don't store them or put them in a log.

## Setup
The Mac writes the names, and offers only what this session's own Claude has. Never keep a list of models in an app.
- `models[]`: `id`, `name`, `detail`, `efforts` (ids, empty if it has no effort setting), `auto` (can use the mode `auto`), `older` (show these behind a button)
- `efforts[]`, `modes[]`, `agents[]`: `id`, `name`, `detail`
- `commands[]`: `name`, `detail`, `hint` (what may follow it, can be empty), `aliases`. The person's skills and Claude's commands. To use one, start a prompt with `/<name>`. It can still be filled when `note` is present.
- `model`, `effort`, `mode`: the ids in use. `model` can be a name that isn't in the list.
- `note`: if present, nothing can be changed. Show it as it is.

Skipping permissions can't be chosen from a phone. If it was chosen on the Mac, it's in `modes` so it can be shown.

To use an agent, start a prompt with `@agent-<id>`.

## Usage
Open a window with this when the person chooses or sends `/usage`, `/cost` or `/stats`, and don't send that as a prompt. Don't keep it on the phone.
- `account[]`: `name`, `value`
- `limits[]`: `name`, `percent`, `resetsAt`, `level` (`normal`, `high`, `full`)
- `note`: why there are no limits
- `day`, `week`: only with `details`. `tips[]` and `groups[].items[]` have `name`, `detail` and `percent`.

## Agents
`id`, `name`, `task`, `doing` (its latest step), `steps`, `state` (`working`, `done`, `failed`, `stopped`), `startedAt`. The last six finished ones stay in the list.

## Recap
From the person's prompt to the end of the run, read from the conversation when asked.
- `seconds`, `outcome`
- `files[]`: changed with Claude's own editing tools. Changes made by commands aren't in it.
- `agents`: how many agents it used. What they changed isn't known, so say so.
- `tests`: the last test run, with `command`, `result` (`passed`, `failed`, or `unclear` when the command hides how it ended, as `| tail` does) and `editsAfter` (files changed after it). Never show `unclear` as passed.
- `question`: the last sentence of Claude's last message, if it's a question

A notification may use the counts and results, but not the file names, command or question.

## Messages
`id`, `kind` (`user`, `assistant`, `tool`, `result`, `note`), `text`, `tool`, `toolId`, `failed`, `time`. A `result` belongs to the `tool` with the same `toolId`.

## Files with a prompt

Send each file first, then the prompt with `files`: the ids, up to 10 and 20 MB together. `text` may be empty then. `POST /api/sessions` takes `files` too. `410` means the Mac no longer has a file: send them all again. Keep the files on the phone until the prompt is confirmed.

Before sending a photo, make it at most 2000 pixels on its longer side and turn HEIC into JPEG. That also leaves out where it was taken. Check that Tailscale is on, because mobile networks use the same addresses.

In the conversation, each file is a `note`, such as "costs.csv attached".
