# Photos, PDFs and CSV files with a prompt (Hariharan)

**Asked for:** add photos, PDFs and CSV files to the chat on the phone, as VS Code's extension allows. Hariharan first wanted an analysis, then asked how files travel, and agreed to the plan.

**What changed**
- Mac: `Files.swift` checks and keeps files, and builds the message. `/api/files/<id>` receives one. Prompts, waiting prompts and new sessions can name files. Large messages to Claude no longer hold up the app.
- Reading a conversation copes with lines of many megabytes.
- iPhone: a + button beside the prompt and in New session, tiles with a remove button, and sending with retries. Photos become JPEG of at most 2000 pixels, without their location.

**Tested:** `scripts/files.py` with real Claude, `PromptawayChecks`, `ios_checks.sh`, and all session tests. Screens as images.

**Next**
- Try it on the iPhone: library, camera, Files, paste.
- **Chandru:** Android needs the same. See "Files with a prompt" in `docs/API.md`.
