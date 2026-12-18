# Say This 2.0.0-beta4

A small macOS voice box for Skydive. Unofficial and independent.

## What changed

- The app waits until you actually use cloud voice before reading your saved OpenAI key.
- It remembers the key in memory for the session. If Keychain access is declined, the app falls back to the Mac voice instead of asking on each phrase. Voice Settings has a retry button.
- Switching to the built-in voice no longer leaves speech waiting for a Keychain prompt. Stop and Mute discard any phrases still waiting.
- macOS may still ask once on the first cloud phrase after you install a new ad-hoc-signed build. The built-in voice does not need a key.

## Download

Requires macOS 13 or later. Download the unnotarized ZIP and `SHA256.txt` from Releases. See the README for the checksum and first-launch steps. No build is needed. Apple silicon and Intel binaries are included, but Intel runtime has not been tested.

## Tests

Core checks on macOS cover lazy reads, concurrent access, fallback after denial, and stopping or switching voices during a simulated prompt. The actual macOS approval dialog and live OpenAI audio were not tested in this build.

MIT, copyright (c) 2026 Maverick Jackson.
