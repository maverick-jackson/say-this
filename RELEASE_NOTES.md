# Say This 2.0.0-beta3

**A voice box for Skydive.** Unofficial and independent. Not affiliated with OpenAI, Skydive or Apple.

Requires macOS 13 or later.

## Changes since beta2

- Fixed Cmd+V (and Cmd+C, Cmd+X, Cmd+A, Cmd+Z) in the settings fields; added a "Paste key from clipboard" button on the key field.
- New menubar icon: a speech bubble with three dots, so it no longer looks like system volume.
- Speaking speed slider (0.8x to 1.25x, default 1.0x) for the built-in and OpenAI voices.
- Clearer status in the panel (built-in offline vs OpenAI cloud) and plainer fallback messages with a next step.
- The text field takes focus whenever the panel is shown; Settings window now resizes and fits small screens.
- Optional local timing probe (`SAYTHIS_PROBE=1`) that prints only timestamps, to find where time to first sound goes. No network speedup is claimed.

## What's in it

- Floating "Say this" text box in the menubar app. Type or paste, press Return, your Mac speaks it.
- Optional Preview mode that speaks finished phrases as you type. Return never repeats spoken text.
- Stop and Mute that cut audio immediately.
- Pick any installed macOS voice, with name, language and quality (Default, Enhanced, Premium) shown, and play a sample.
- Optional OpenAI cloud voice (Realtime API, `gpt-realtime-2.1-mini`) using your own key. Off by default. Key stays in your macOS Keychain. Only the text you choose to speak is sent, and only when the toggle is on. The cloud voice is AI-generated and the app labels it.
- Built-in voice is the default and works offline. No telemetry.

## Download

Files on the release page:

- `SayThis-2.0.0-beta3-unnotarized.zip`
- `SHA256.txt` (check it with `shasum -a 256` before opening)

## Please read before opening

- **Not notarized.** It is ad-hoc signed, with no Apple Developer ID. macOS may block the first launch. If you trust the download, use System Settings > Privacy & Security > Open Anyway. Details are in the README.
- A signed and notarized build is not available yet.

## What has and has not been tested

- Automated logic checks pass on a Mac.
- The universal ZIP launches on Apple silicon. **Not run on Intel.**
- Automated cloud voice checks use a simulated server. Timing and verbatim accuracy are not guaranteed.
- Skydive typing into the field was confirmed by hand once. Other Skydive versions are untested.

## Known limits

- Some Macs can show repeated Keychain prompts after an update or when opening Voice Settings. No key is needed for offline speech. If you only want offline voice, deny the prompt and leave the cloud option off. A fix is in progress.

- One cloud provider (OpenAI). Phrases over 1,000 characters use the built-in voice.
- Unsigned by a developer identity, so no auto-update.

## License

MIT, copyright 2026 Maverick Jackson. See `LICENSE`.
