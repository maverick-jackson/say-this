# Say This 2.0.0-beta2

**A voice box for Skydive.** Unofficial and independent. Not affiliated with OpenAI, Skydive or Apple.

First public beta of the prebuilt app. Requires macOS 13 or later.

## What's in it

- Floating "Say this" text box in the menubar app. Type or paste, press Return, your Mac speaks it.
- Optional Preview mode that speaks finished phrases as you type. Return never repeats spoken text.
- Stop and Mute that cut audio immediately.
- Pick any installed macOS voice, with name, language and quality (Default, Enhanced, Premium) shown, and play a sample.
- Optional OpenAI cloud voice (Realtime API, `gpt-realtime-2.1-mini`) using your own key. Off by default. Key stays in your macOS Keychain. Only the text you choose to speak is sent, and only when the toggle is on. The cloud voice is AI-generated and the app labels it.
- Built-in voice is the default and works offline. No telemetry.

## Download

Files on the release page:

- `SayThis-2.0.0-beta2-unnotarized.zip`
- `SHA256.txt` (check it with `shasum -a 256` before opening)

## Please read before opening

- **Not notarized.** It is ad-hoc signed, with no Apple Developer ID. macOS blocks the first launch. If you trust the download, use System Settings > Privacy & Security > Open Anyway. Details are in the README.
- A signed and notarized build is not available yet.

## What has and has not been tested

- Automated logic checks pass on a Mac.
- The universal ZIP launches on Apple silicon. **Not run on Intel.**
- **The OpenAI cloud voice has not been tested live.** It is tested against a simulated server only. Voice quality, speed to first sound, and exact word-for-word reading are unknown. Nothing here promises any of them.
- Skydive typing into the field was confirmed by hand once. Other Skydive versions are untested.

## Known limits

- One cloud provider (OpenAI). Phrases over 1,000 characters use the built-in voice.
- Unsigned by a developer identity, so no auto-update.

## License

MIT, copyright 2026 Maverick Jackson. See `LICENSE`.
