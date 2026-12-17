# Say This

**A voice box for Skydive.**

Say This is a small menubar app for macOS. It gives you a floating text box: type or paste something, press Return, and your Mac says it out loud. The box is a plain text field, so tools like Skydive can click into it, type, and press Return to speak.

Say This is an unofficial, independent project. It is not affiliated with, endorsed by, or sponsored by OpenAI, Skydive, Apple or xAI. Those names belong to their owners and are used here only to say what the app works with.

## What it does

- Speaks what you type when you press Return. That is the default.
- Optional Preview mode: speaks finished phrases as you type, plus a phrase you have stopped typing for a moment. Pressing Return does not repeat anything already spoken.
- Stop and Mute buttons that cut audio right away.
- Uses the voices already on your Mac. You can pick any installed voice and play a sample.
- Optional cloud voice from xAI, using your own API key. Off by default.

## Privacy

- The default is the built-in macOS voice. It works offline and needs no account or key.
- No telemetry, no analytics, no accounts. The app does not use the microphone, record the screen, or read other apps.
- Cloud voice is opt-in. Only when you turn on "Send spoken text to xAI" is the text you choose to speak sent to xAI over HTTPS (after stripping control and invisible characters), together with the voice name. Nothing is sent while it is off or muted.
- Your xAI key is entered in a secure field and stored in your macOS Keychain on this Mac only. It is not written to files or logs.
- Cloud usage is billed by xAI to your own account. Check their pricing and your credit yourself.
- If the cloud voice fails before any audio plays, the built-in voice speaks the phrase instead. If it fails after audio has started, the phrase is not repeated.

## Download and open

The prebuilt beta is in testing and is not publicly downloadable yet. These steps apply when it is released. Requires macOS 13 or later.

1. Download the ZIP and `SHA256.txt` from the [Releases page](https://github.com/maverick-jackson/say-this/releases).
2. Check the file: in Terminal run `shasum -a 256 SayThis-*.zip` and compare the result with `SHA256.txt`. If they differ, do not open it.
3. Unzip it and drag **Say This** into Applications.
4. The app is **not notarized by Apple** (it has no paid Apple Developer ID behind it; it is only ad-hoc signed). macOS may block the first launch. If you trust the download:
   - Double-click Say This and click Done on the warning.
   - Open System Settings > Privacy & Security, scroll to Security, and click **Open Anyway** next to the Say This message.
   - Confirm with your password or Touch ID.

   This approves this one app. It does not turn off any macOS protection. Do not do it for a copy you do not trust.
5. A speaker icon appears in the menubar and the "Say this" panel opens. Type, press Return.

## Using it

- **Voice settings** (button in the panel, or the menubar icon): choose an installed voice and press Play sample.
- Better voices are free from Apple: System Settings > Accessibility > Spoken Content > System Voice > Manage Voices. Download an Enhanced or Premium voice, then press Refresh list in Say This. The app never downloads voices itself.
- **Cloud voice (optional):** create your own key in your xAI console, paste it into Voice settings, save it, then turn on the cloud toggle. Use a key made just for this app.
- Shortcuts: Stop is Cmd+. and Mute is Shift+Cmd+M.

## Testing status

- Automated checks for the text chunking, request building, Keychain handling, cancellation and fallback logic pass on a Mac.
- The release ZIP is a universal build (Apple silicon and Intel). It has been launched on Apple silicon only. **It has not been run on an Intel Mac.**
- The xAI cloud voice has **not yet been tested live** with a real key. Audio quality, delay before speech, and whether xAI starts sending audio before the whole clip is ready are unknown. Do not rely on cloud voice timing.
- Skydive handoff to the text field has been confirmed to work by hand. It has not been tested across Skydive versions.

## Build from source (optional)

You do not need this if you use the download above. You need Xcode or the Xcode Command Line Tools.

```
git clone https://github.com/maverick-jackson/say-this.git
cd say-this
swift build
swift run SayCoreCheck   # runs the checks, should end with ALL PASS
swift run SayThis        # starts the app
bash scripts/package.sh  # builds Say This.app and a ZIP with a checksum in dist/
```

`package.sh` ad-hoc signs the app. It does not use a Developer ID and does not notarize.

## Known limits

- Unnotarized, so the first-launch approval above is needed.
- Cloud voice is one provider (xAI) with one request per phrase. Phrases over 5,000 characters use the built-in voice.
- English-language UI only.

## License

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 Maverick Jackson.
