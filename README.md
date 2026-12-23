# Promptaway

Use the Claude Code sessions on your Mac from your phone.

A small menu bar app keeps your Mac awake, lists your Claude Code sessions and lets phones you pair read them, send prompts and answer Claude's questions. There's an Android app in `android/`, and any phone can use the web page that the Mac serves. An iOS app comes next.

## Build and run

Needs macOS 15 or later, Apple's Command Line Tools (`xcode-select --install`) and Claude Code, signed in. Xcode isn't needed yet.

```sh
./scripts/build-app.sh
open dist/Promptaway.app
```

Then work through **Before you leave** in the app's window until all four panes are lit, and pair your phone under **Phones**.

## Using the same sessions in VS Code and on your phone

In the Mac app, open **Sessions** and choose **Connect**. Then reload any VS Code window that was already open. Sessions that aren't connected can be read on the phone, or continued in a copy.

## Android app

Needs JDK 17 and the Android SDK.

```sh
cd android
./gradlew :app:assembleRelease
adb install -r app/build/outputs/apk/release/app-release.apk
```

## Reaching your Mac from home

Install [Tailscale](https://tailscale.com/download) on the Mac and the phone, and sign in to the same account on both. Promptaway finds it by itself. Turn Tailscale on before you scan the pairing code.

Without Tailscale you can try it on trusted Wi-Fi by switching on **Allow phones on this Wi-Fi**. That traffic isn't encrypted.

## Test

```sh
swift build
.build/debug/PromptawayChecks    # quick checks
python3 scripts/integration.py   # real server and real Claude, short prompts on the haiku model
python3 scripts/shared_session.py   # one conversation shared by an editor and a phone
python3 scripts/phone_ui.py      # the phone page in mobile WebKit, needs Playwright
./scripts/snapshots.sh           # draws every Mac screen to dist/snapshots
```

## Working on this project

Start with [CLAUDE.md](CLAUDE.md). It loads the shared context that everyone's Claude reads and updates.
