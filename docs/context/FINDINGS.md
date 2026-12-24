# Findings

Facts that took effort to learn. Checked on 2026-12-23 with Claude Code 2.1.312 unless noted. On 2026-12-24 the session tests also passed with 2.1.358.

## Claude Code
- Running it for an app: `claude -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages --permission-prompt-tool stdio`. The `stdio` value and the control messages below are what we observed. The docs we read don't describe them, so recheck after Claude Code updates.
- Permission request: `control_request` with subtype `can_use_tool`. Reply with `control_response` holding `{behavior: "allow", updatedInput}` or `{behavior: "deny", message}`.
- `AskUserQuestion` arrives the same way. Allow it with `updatedInput.answers`, a map from question text to the chosen label.
- Stop a turn: send `control_request` with subtype `interrupt`. The turn ends with an error result, which isn't a failure.
- Queueing, tested on 2.1.312: a user message with `priority` `later` waits for the turn to end, and with none it's slipped in between two tool calls. `now` waits for the running command, so forcing needs an `interrupt`. That stops a command at once, and queued messages then run. `cancel_async_message` (`message_uuid`) drops a queued one.
- `background_tasks` moves running commands to the background, and the turn goes on. It only works after `system/task_started`, about 5 s into a command. Before that it succeeds but does nothing. `system/background_tasks_changed` lists what's still running, and Claude takes a turn by itself when one ends, so don't close that process.
- Settings, tested on 2.1.274 and 2.1.357: `initialize` returns `models`, `agents` and `current_permission_mode` without a prompt, in about a second or less. `set_model`, `set_permission_mode` and `apply_flag_settings` (`effortLevel`) work in the middle of a turn. `get_settings` returns the model and effort in use under `applied`, and also all settings, so never log it.
- `initialize` also returns `commands`: skills and commands with `name`, `description`, `argumentHint` and `aliases`, about 54 KB for 105 of them. `system/commands_changed` carries the new list. A prompt starting with `/<name>` runs one, also when the phone sends it.
- `get_usage` returns the plan's limits (`rate_limits.limits`) without a prompt. With `skip_behaviors` it takes 0.3 s. Without it, it also reads recent sessions for `behaviors`, which took about 4 s. The extension's own code calls this experimental, so recheck it after updates. `initialize` returns the `account`.
- A mode change is announced to everyone with `system/status` and `permissionMode`. A model or effort change isn't announced.
- `auto` is refused if the model doesn't support it. `bypassPermissions` is refused unless Claude was started with it allowed.
- After a command moves to the background, Claude sometimes keeps watching it with `Monitor`. The turn then goes on, and waiting prompts wait too. Haiku did so in 4 of 6 test runs, and 2 of those were too slow for the test.
- A brand-new session is probably listed as closed for a moment, until `claude agents` reports it. It fits one failed test run but wasn't seen directly.
- Agents show up as `task_started`, `task_progress`, `task_updated` and `task_notification` with `task_type` `local_agent`. In 2.1.274 they ran in the background and the turn ended before they did.
- `@agent-<name>` in a prompt starts that agent, also with `-p`.
- `--resume <old> --fork-session --session-id <new>` lets us choose the copy's id.
- `claude agents --json` lists VS Code sessions too, although the docs are unclear. It takes about 0.1 s and 146 MB while it runs.
- Conversations are at `~/.claude/projects/<folder>/<session id>.jsonl`. The format is internal. One real file was 1.6 GB, and most bytes are records we don't need. Skip rows with `isMeta`, `isSidechain`, or an `origin.kind` other than `human`.
- A conversation file holds its titles in `custom-title` and `ai-title` rows (the newest counts), and `entrypoint` says what started it: `claude-vscode`, `cli` or `sdk-…`. The first and last few hundred KB are enough.
- Saved messages can reach us before the last live text for the same message, so the phone must drop late live text.
- A Mac can have several copies of `claude`. Hariharan's had a forgotten 2.1.119 in `~/.local/bin` beside 2.1.274 from npm. The old one has no `agents --json`, so the app showed no sessions at all. We take the newest copy that can list sessions.
- VS Code's extension brings its own `claude`, often newer than the terminal's: 2.1.357 with Opus 5.6 and Sonnet 5.6, beside 2.1.312 without them on Chandru's Mac, where automatic updates are off. The terminal's was then updated to 2.1.358 by hand. VS Code removes the old one when it updates.
- Apps opened from Finder get a bare `PATH`. We ask the login shell for the real one.

- When Promptaway joins a session that's already working, it doesn't know since when. The recap goes back to the person's last prompt before that. `workingSince` can be up to about 12 s late for a session just started in VS Code.
- Swift's regular expressions have no lookbehind, and `\b` sees no word boundary after the colon in `:app:test`.
- An agent may use a command that needs permission just to find a file. Tests that wait for an agent must answer it.
- Files in a prompt, tested on 2.1.274: `content` is a list. Photos are `image` blocks with base64, PDFs are `document` blocks with base64 and a `title`, and text files are `document` blocks with `source.type` `text`. The person's text comes last and may be missing. `--replay-user-messages` sends them back whole. The conversation file keeps them, so one line can have 27 MB.
- A Claude that's just starting doesn't read its input yet, and a pipe holds 64 KB. Writing a photo directly would stop the hub's queue, so large messages have their own queue.

## Sharing a session with VS Code (tested with extension 2.1.357)
- `claudeCode.claudeProcessWrapper` gets the real `claude` path as its first argument. VS Code also uses it for short calls without `--input-format stream-json`, which must pass straight through.
- Two writers on one `claude` stdin work. Prompts queue, and `--replay-user-messages` echoes each one, which VS Code shows even if it didn't send it.
- When the phone answers a request, send VS Code a `control_cancel_request` with the same id and it closes its box. Drop its late reply.
- Sessions opened before the setting changed aren't connected until their VS Code window is reloaded.
- With any wrapper set, the extension switches off its tools for open tabs and terminal output.
- Terminal sessions have no such setting. Ideas not tried: channels (research preview), or the session's documented message socket, which can't approve anything.
- `proc_pidpath` fails while a running program's file is missing, works again once a file is back at the same path, and follows a moved folder.
- After Promptaway restarts, its old `claude` lives on for a moment under process 1. Remember our process ids, or it looks like someone else's session.
- When VS Code's Claude is closed with SIGTERM, the tab stays and its next message starts Claude again with `--resume`, using the wrapper setting as it is now. So a session from before Connect becomes connected without a reload.
- An exited process whose parent hasn't collected it still answers `kill(pid, 0)`. `proc_pidinfo` fails for it.
- A process can exit between two looks at it. Check that it's alive right before deciding it's someone else's, or its session flashes as read-only.
- SIGINT makes `claude -p` with stream-json exit 0 in under a second, idle or busy. Busy, it ends the turn as Stop does. SIGTERM gives 143 and SIGHUP 129. VS Code (extension 2.1.357) shows "Claude Code stopped unexpectedly" for any other exit than 0, and never starts Claude again by itself after SIGHUP, SIGINT or SIGTERM. So moving a session uses SIGINT, with SIGTERM after 3 s only if needed.
- Each bridge uses about 3.4 to 4.1 MB.

## Android
- One UI puts the same view into the Now Bar (at most 125 px high), the card, and a collapsed card (about 80 px). An image with `adjustViewBounds` and free size fits all three. It uses our app's colours, so it needs `values-night`.
- A `Chronometer` with the format `"\u200B %s"` and one line hides itself when there's no room.
- `hasPromotableCharacteristics()` says, also on a Samsung phone, whether Android would accept the standard Live Update.
- Media and other cards can cover ours in the Now Bar.
- Folding recreates the activity, so state that must last belongs in `AppModel`.
- A notification becomes a Live Update (Android 16 and later) with the `POST_PROMOTED_NOTIFICATIONS` permission, `EXTRA_REQUEST_PROMOTED_ONGOING`, a title, ongoing, not colorized, a channel above the lowest importance, and the standard, BigText, Call, Progress or Metric style. `dumpsys notification` then shows `PROMOTED_ONGOING`. Tested on an Android 17 emulator with a foreground service's notification on a low-importance channel.
- Without `setShortCriticalText`, the status bar shows the running time. "Needs you" fits. `ProgressStyle` shows two lines of text and cuts the rest.
- **Samsung's live notifications** (read from One UI 9 on the Fold and tried there, 2026-12-24). All extras start with `android.ongoingActivityNoti.`:
  - `style` 1 plus the manifest entry `com.samsung.android.support.ongoing_activity` gets an app into One UI's list, but the chip stays hidden ("Not promoted state") unless Samsung lists the app, `automation` is set, or `enable_notification_nowbar_test` is 1. There's no switch for a single app.
  - `automation` makes the standard layout say "Gemini Intelligence" (`notification_automation_app_name`), adds a rainbow glow, and shows the Gemini app's icon in the Now Bar, always.
  - `expandedRemoteView` is removed by the phone for apps not on Samsung's list. `chipExpandedView` and `chronometerRemoteView` aren't. The second takes any view, and with position 2 it fills the row under the title, in the card and in the Now Bar (471 x 125 px there).
  - With `nowbarRemoteView`, the Now Bar also draws its own text on top. Don't use it.
  - A log line `call chip list: []` appears even when the chip is showing, so it proves nothing. We once read it as a refusal.
- An `<animated-image>` with `autoStart` moves by itself in views the system draws for us (chip, card, Now Bar).
- `LivePreview` in the debug build shows any mix of agents on a real phone without a Mac. While someone uses the phone, don't take screenshots of it.
- `uiautomator dump` fails while a running time is on screen. Tap by position.
- A `BasicTextField` given a plain `String` keeps its cursor where it was when the text changes from outside, so a skill or agent picked from a list left typing in the middle. Use a `TextFieldValue` and put the cursor at the end on outside changes.
- `PromptawayChecks serve` lists all of the Mac's real sessions, read-only, next to the test's own. Screenshots from emulator tests therefore show their names: keep them out of the repo, and tap only the test's session.
- Android 17 asks before an app may reach local network addresses (`ACCESS_LOCAL_NETWORK`).
- Compose lists hold their place when a row is added, so a new message lands out of view in a reversed list. Call `requestScrollToItem(0)`.
- Accessibility tools can't see the text field's placeholder. Look for the "Prompt" label.
- The Z Fold 8's cover is 475 x 751 dp and its inner screen 932 x 704 dp.
- A `LazyColumn` with two equal keys closes the app. The same conversation can be open twice on the Mac, so ids aren't unique by nature. The Mac now lists each once.
- A foreground service still gets network in Doze (tested on Android 16). Start it with `startService` from `onStop`, then `startForeground`. `startForegroundService` closes the app if it's stopped before it's up.
- An emulator without a PIN has no lock screen, so waking it returns straight to the app.
- Some Wi-Fi networks stop devices reaching each other. Tailscale still works there, for the app and for `adb connect`.

## The Mac's screen
- While the Mac is locked, macOS stops sending pictures of app windows after about 1 s. Ask again when it's unlocked.
- Changing a running stream's filter or crop takes about 25 to 90 ms, and listing all windows about 3 ms.
- A process can capture its own windows without permission, but Accessibility on itself returns only the app, so resizing can't be tested on a window of the test's own.
- One window against the whole screen, on a pretend 3.3 Mbit/s link with made-up windows, two runs each: 48 and 53.5 against 49 and 31 frames a second (median), longest stop 0.18 against 0.27 s. Smoothness gains a little. Sharpness is the real gain: text about twice as large, with about 42% fewer pixels (calculated).
- ScreenCaptureKit sends frames only when the screen changes, at most as often as the display refreshes. A MacBook Air's display is 60 Hz, so 120 fps would need a ProMotion Mac.
- Tailscale used a relay (DERP, Amsterdam, about 65 ms there and back) between the Fold and the Mac on the same office Wi-Fi, which looked like it kept devices apart. The Mac's own network allowed UDP with simple mapping, so elsewhere a direct connection is likely.
- On 2026-12-24 the Fold and the Mac were again on the office Wi-Fi through the Amsterdam relay, with 65 to 147 ms round trips. The picture froze for 2 to 6 s at a time. We blamed the relay at first, wrongly: see the next entry. Mobile data on the phone gave a direct path before, though it can fall back to a relay too.
- **The freezes were our own pacing, not the network.** On the Fold the picture stopped for 5 to 6 s, again and again, while sound on the same connection had no gaps. 5 s was our timeout for an unconfirmed frame. A phone's decoder may keep the newest frame until another arrives, and the Mac sent nothing more until that frame was confirmed. A pretend phone that keeps one frame showed the same stops (3.9 and 4.9 s). Those waits also looked like a slow network, so quality and size dropped for nothing. That the Fold's own decoder does this fits its log but wasn't seen directly.
- The bit rate the phone reports is what the Mac chose to send, not what the link can carry. We once read about 1 Mbit/s as the relay's limit. It wasn't measured.
- **Never set a VideoToolbox property while holding a lock the encoder's callback needs.** It waits for the encoder, which waits for the lock. This froze the whole Mac app in a test, because it happened on the hub's queue. `hold.py` in the scratchpad now asks for `/api/state` all through a video test.
- The encoder gives each frame the bits for the time since the last one. After a wait it makes a huge frame, which causes the next wait. Our own clock counts a pause as a 30th of a second at most. That took a scrolling window from about 6 to 20 fps up to about 50 on a 3.3 Mbit/s link.
- `ios_checks.sh` got no picture while an iPhone build ran beside it, and passed alone. Run it by itself.
- Don't run several pretend phones at once while someone mirrors the Mac: they share its video encoder, slow the real picture, and make results vary a lot from run to run.
- Confirmations that arrive bunched together made a 3.3 Mbit/s link look like 50. Count their bytes with the next one.
- `DataRateLimits` had no visible effect with low-latency rate control.
- The path to the Fold through the Amsterdam relay carried 3.1 to 3.4 Mbit/s (3 MB sent with `adb push`, three times).
- The Fold's decoder (`c2.qti.avc.decoder.low_latency`) takes a new picture size from a key frame without a restart, given `KEY_MAX_WIDTH` and `KEY_MAX_HEIGHT`.
- A pretend phone must behave like a real one: ours confirmed every frame at once, and its screen never rested, so our pacing tests passed while the real picture froze.
- With pacing by confirmations, a fixed number of frames in flight doesn't bound the delay: when frames are held back, the encoder makes each one bigger to keep its bit rate. Bound the age of the oldest unconfirmed frame instead, and lower the bit rate when round trips grow.
- `scripts`-style tests of pacing need a screen that changes a lot: `PROMPTAWAY_SCREEN_TEST=busy` draws noise at 60 fps. Until 2026-12-24 the test screen skipped pacing entirely.
- Before the 60 fps changes, the picture ran at about 28 fps, typically about 45 ms behind with the Fold's clock corrected, and the slowest tenth over 200 ms.
- In a synchronous decode loop a frame can wait for the next one to arrive before it's shown. MediaCodec's callbacks show each one at once.
- Android shows "Viewing full screen" the first time an app hides the system bars, and it takes focus until dismissed.

- macOS's AudioConverter encodes Opus (`kAudioFormatOpus`, 960 frames a packet). Android's MediaCodec decodes it given `csd-0` (OpusHead), `csd-1` (pre-skip in ns) and `csd-2` (seek pre-roll in ns).
- The platform `BiometricPrompt` needs `USE_BIOMETRIC` in the manifest, or it throws and closes the app.
- ScreenCaptureKit delivers system sound with `capturesAudio`, under the same Screen & System Audio Recording permission.
- `CGSessionCopyCurrentDictionary` says whether the screen is locked, and distributed notifications `com.apple.screenIsLocked` and `com.apple.screenIsUnlocked` say when that changes.

## Policy (Anthropic's legal and compliance page)
- People may sign in to the unmodified binary with their own subscription. Third-party apps may not offer Claude login or handle credentials.
- The docs don't clearly cover an app like this. Ask in writing before a public release.
- Employers may restrict Remote Control. Get their approval before using Promptaway with work code.

## macOS
- **Staying awake with the lid closed:** `IOConnectCallScalarMethod` with `kPMSetClamshellSleepState` on `IOPMrootDomain` works without root on macOS 27.2.1, also from our signed app. In Apple's published source it counts on battery too. `PreventUserIdleSystemSleep` alone doesn't stop lid sleep.
- **That switch alone isn't enough.** On 2026-12-24 at 15:35:57 another app's notification lit the display of a closed, locked Mac. WindowServer then held `PreventSystemSleep` ("DMGrace") for 10 s. When it let go, `powerd` worked out the switch anew and cleared it (`EvaluateClamshell. Disable : 0`), and the kernel slept in the same millisecond ("Clamshell Sleep"). `powerd` set it again 37 ms later, too late. The same must happen when an external display goes. It isn't cleared when the process that set it ends.
- `pmset -a disablesleep 1` (`SleepDisabled` on `IOPMrootDomain`) is checked before everything else in the kernel, also before its own low battery and heat limits, so the app must let go by itself at 10% and at critical heat. It needs root.
- A closed Mac that slept wakes for a few seconds now and then, and heat limits are far stricter then. A "Thermal Emergency Sleep" two minutes after falling asleep didn't mean the Mac was too hot while it worked.
- `AppleClamshellCausesSleep` in `ioreg` is only refreshed when the lid, the charger or a display changes, so it looks wrong right after switching. The truth is in the log: `/usr/bin/log show --last 10m --predicate 'process == "kernel" AND eventMessage CONTAINS "setClamShell"'`. `(0->2)` is on, `(2->0)` is off. In zsh, plain `log` is a different command. `pmset -g log | grep -i -E "clamshell|sleep"` says whether the Mac slept and why. Our own notes: `/usr/bin/log show --last 1h --predicate 'subsystem == "com.promptaway.mac"'`.
- A Mac that doesn't sleep when its lid closes also doesn't lock. `pmset displaysleepnow` turns the display off without administrator rights, and macOS then locks as the Lock Screen settings say.
- **Display made of software:** `CGVirtualDisplay` in CoreGraphics works on macOS 27.2 without an entitlement, also from an ordinary signed program, in about a second and with Retina sharpness. `CGConfigureDisplayMirrorOfDisplay(builtIn, ours)` makes it the main display with all windows. After that, releasing it isn't enough: macOS keeps it until our process ends, unless `CGRestorePermanentDisplayConfiguration()` follows. ScreenCaptureKit lists a new display a moment later.
- **Once the displays of a closed Mac sleep, an ordinary app can't wake them.** `IOPMAssertionDeclareUserActivity` is accepted and does nothing until the lid opens (seen on battery, also with a software display there). A notification can, with an assertion called `DisplayWake`, but macOS refuses that to us ("not entitled"). Then a software display is switched off with the rest, arranging displays waits 10 s and fails with 1014, there's no picture, and typed passwords reach nothing. This is what broke the closed Mac's screen on 2026-12-24 at 19:36: we had turned the display off to lock the Mac.
- With the lid closed on a Mac that was already locked, the displays stayed on by themselves for the 40 s we saw. macOS tells the panel about the lid, but we didn't measure whether it's really dark.
- `SACLockScreenImmediate` in the private `login.framework` locks without turning displays off. It isn't documented, so it's looked up by name.
- With the lid closed, the built-in display still counted as online and active, so counting displays doesn't say that the lid is closed.
- Low Power Mode: `pmset` needs root (`-b` for battery, `-c` for the charger), and the private `_PMLowPowerMode` call never came back for an ordinary program. The Shortcuts action `is.workflow.actions.lowpowermode.set` exists on the Mac. `shortcuts sign --mode anyone` makes a file anyone can add, and it holds no personal data.
- Instant Hotspot: `SFRemoteHotspotSession` wants `com.apple.private.sharing.hotspot`. macOS 27 still answers without it, but reports the program to Apple. Don't use it.
- The Wi-Fi menu can be read with Accessibility. Its button is `com.apple.menuextra.wifi` in `com.apple.MenuBarAgent` (Control Center before macOS 27), and the open menu is a window of `com.apple.controlcenter`. Networks are check boxes named `wifi-network-<name>` under headings. Look only at that menu: other apps' menus can hold private things, such as a clipboard history.
- An iPhone's hotspot always gives addresses in 172.20.10.0/28.
- Chip temperatures can be read without administrator rights through `IOHIDEventSystemClient` (page 0xff00, usage 5, names with `tdie`). It isn't documented, so the app must work without it.
- launchd ends everything in a job's process group with it, so the guard starts in its own session (`POSIX_SPAWN_SETSID`).
- ExpressVPN also uses 100.64.0.0/10, so an address in that range doesn't prove Tailscale is on. Tailscale also has an `fd7a:115c:a1e0::/48` address on the same interface. A tailnet with IPv6 switched off wouldn't be detected.
- A login item made with `SMAppService.agent` starts a second copy at once. That copy closes the first and takes over, so crash protection starts immediately.
- `KeepAlive` with `SuccessfulExit = false` restarts after a crash but respects Quit.
- An open lid doesn't stop idle sleep. We hold `PreventUserIdleSystemSleep`.
- SwiftUI apps build with Command Line Tools only. Tests and iOS need Xcode.
- SwiftPM's `Bundle.module` doesn't suit a signed app, so the build script copies `web/` into Resources.

## iOS (checked with Xcode 27.3)
- **Live Activity:** needs a widget extension with its own app id that begins with the app's, `NSSupportsLiveActivities`, and the same `ActivityAttributes` type in both. It built and signed with a free Apple account. It isn't available in the Mac build that draws the screens, so the extension is left out there (`platformFilter = ios`), and the card's view lives in `ios-app/Shared`, where it can be drawn as an image. A new one can only be started while the app is in front, so we do it when the app becomes inactive.
- **Motion in widgets and Live Activities:** `Text(date, style: .timer)` with a custom font whose ligatures turn two digits into a picture. Several of them a fraction of a second apart really change apart, so with masks of the same kind 8 pictures a second work. Seen in SwiftUI on the Mac, with no empty picture in two recordings of 96. **Not seen in the real island yet.** The idea is known from Bryce Bostwick's WidgetAnimation (MIT), the code and fonts are ours. SwiftUI draws nothing if the ligature names the colon, or if a letter is completely empty: a lone point in two corners is enough. From ten minutes on the minutes become a picture too and must be cut off.
- The opened Dynamic Island is at most 160 points high, and what stands in its `.bottom` region starts below the camera. From Apple's guidelines, not measured.
- Hundreds of such times in one window are too many, and some pictures stay empty. One film is 32.
- An app group must be registered with the Apple account, and Xcode didn't do that from the command line with a variable in its name. `keychain-access-groups` needs nothing. The first group in the list is where entries without a group go, so the app's own must come first.
- A session run by the Promptaway app is its child process. Restarting the Mac app from inside such a session ends that session's own turn: check the parent process first.
- **Creating `AVAudioEngine` can block for about 2 s.** On the picture's queue it held up the video. It has its own queue now.
- Touches: SwiftUI's gestures wait and follow one finger. A plain `UIView` with `isMultipleTouchEnabled` gets every finger at once, and needs `editingInteractionConfiguration = .none`, or three fingers mean undo.
- `.environment(\.colorScheme, …)` on part of a screen also turns colours made with `UIColor`'s dynamic provider, so a dark card in a light app needs no second set of colours. Seen in the Mac build.
- `@Observable` allows one variable per `var` line.
- `AVSampleBufferVideoRenderer.displayedPixelBuffer()` gave nothing in the Mac build, though the picture was on screen.
- A real iPhone draws ⇧ ⇪ ⇥ ⌫ ⌥ tiny or wrong beside our font, though the Mac build looks right. The keys use Apple's symbols instead.
- `scripts/ios_live.sh` shows a made-up Mac screen on a real iPhone and uses its controls by itself. It takes over the phone for about 20 seconds, so ask first. It takes screenshots only while the app is in front.
- A Mac with a still, silent screen may send nothing for a while, so the iPhone relies on TCP keepalive and not on a read timeout. Android gives up after 15 s and reconnects, which may show as a short interruption with sound off. Not checked on a phone.
- `BGContinuedProcessingTask` (iOS 26) must be asked for while the app is still in front, so we do it when the app becomes inactive, not when it's in the background. Its id must start with the bundle id and be listed in Info.plist, where a `.*` ending is allowed. It isn't available to the Mac build that draws the screens. On iOS 27.3 it was granted at once and needed no entitlement, also with a free Apple account. It shows in the Dynamic Island with a button to stop it, and with a "!" once it ended without success. It can't be hidden, so we stopped using it on 2026-12-25.
- `devicectl device process launch --console` shows what the app prints, also in the background, and launching `com.apple.Preferences` puts our app out of sight. That tests notifications without touching the phone. Look for a Focus (the bed or moon icon) before deciding that a notification is missing.
- In a text field that grows, the return key types a new line instead of calling `onSubmit`, so the question field watches for one. From SwiftUI's known behaviour, not yet tried on a phone.
- A free Apple account can have 3 of its apps on a phone at once, and each stops opening after 7 days until it's installed again. `scripts/install-ios.sh` does that.
- `URLSession`'s `bytes.lines` also splits on characters such as U+2028, which may appear inside our JSON. Split on the newline byte instead.
- A request's timeout also covers connecting, so a 35 second one would hold up reconnecting to a Mac that's gone. Limit the opening separately.
- iOS has no direct way to ask whether local network access is allowed. An `NWConnection` that waits with `localNetworkDenied` tells us, also while iOS is still asking.
- Mobile networks use 100.64.0.0/10 too. The app looks for Tailscale's `fd7a:115c:a1e0::/48` address to say whether it's on.
- `xcrun devicectl device capture screenshot` takes screenshots of a real iPhone.
