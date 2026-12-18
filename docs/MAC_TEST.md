# Mac test steps (maintainer)

Endpoint used by the cloud voice: `wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1-mini`, header `Authorization: Bearer <your key>`. One short-lived WebSocket per phrase. Events sent: `session.update`, `conversation.item.create`, `response.create` (audio output only, no tools, turn detection off, no input audio). Audio read from `response.output_audio.delta` (base64 PCM, 24 kHz, 16-bit mono), finished on `response.done`.

## 1. Build and offline checks (no key, no network)

```
cd <path>/say-this-menubar-v4
swift build
swift run SayCoreCheck     # expect ALL PASS (includes mock Realtime protocol, cancel, timeout, fallback)
swift run SayThis
```

Confirm the built-in voice works with cloud off, Preview mode, Stop and Mute.

## 2. Free failure-path check (one rejected handshake, no cost)

Voice settings: save any fake string as the key, turn on the cloud toggle, press Return on a short phrase. Expect: the built-in voice speaks and the status shows "Cloud voice failed (key rejected); used system voice." Then Remove key.

## 3. Live smoke (spends a little of the owner's credit)

Needs a key created in the OpenAI dashboard (owner does this in his own browser): a separate project, spend limit set, key with Model capabilities "Request". The model is not on the free tier. Keep it to about five short neutral phrases.

1. Save the key (secure field), turn the cloud toggle on, check "AI voice on" appears.
2. Return on "Testing one two three." Note the "First speech" ms and whether audio is clean (noise or wrong speed means the PCM format assumption is wrong).
3. Check it reads the words as typed. If it answers or paraphrases instead, report the phrase (the docs give no verbatim guarantee).
4. Start a long phrase, press Stop: audio cuts at once. Press Mute mid-phrase: same.
5. Turn Wi-Fi off, Return: built-in voice speaks after the timeout, nothing repeats.
6. Check the OpenAI usage page for cost of the run. Remove the key and delete or disable it in the dashboard afterwards.
7. Confirm the key is in no file: `grep -r "sk-" ~/Library/Preferences/ 2>/dev/null` should find nothing from Say This. The key lives only in the login Keychain item `SayThis` / `openai-api-key`.

## 4. Package

```
bash scripts/package.sh
```

Fill in the "Tested" lines of `dist/BUILD-INFO.txt` honestly. Intel stays NOT TESTED unless run on an Intel Mac. Do not publish before the owner's final review.

## 5. Beta3 candidate: focused Mac QA (no real key needed unless marked)

Build and offline checks first (`swift build`, `swift run SayCoreCheck` must print ALL PASS).

Keyboard and menu
1. Launch. In the Say this field press Cmd+V, Cmd+C, Cmd+X, Cmd+A, Cmd+Z: no beep, text behaves.
2. Voice settings, click the key field, Cmd+V a throwaway string (use a fake `sk-proj-test123`): it pastes as dots. Click "Paste key from clipboard": same result. Clear the clipboard first and click it: shows "The clipboard has no text."
3. Menubar: icon is a speech bubble with dots, dark and light menubar, hover shows "Say This"; VoiceOver reads "Say This".
4. Close the panel (Cmd+W), then menubar > Show Say this: the text field has focus (type immediately).

Speed (built-in, no key)
5. Set 0.8x, press Play sample, then 1.0x, then 1.25x. Time the same sentence with a stopwatch or count words per minute; confirm 0.8x clearly slower and 1.25x clearly faster, voice pitch unchanged. Record the approximate ratios (the local mapping is an estimate).
6. Quit and relaunch: the slider keeps its value. Reset returns 1.00x.
7. Stop and Mute still cut audio at every speed.

Status and fallback
8. Cloud off: panel status shows "Voice: built-in (offline)". With a fake key and cloud on: shows "Voice: OpenAI cloud (AI-generated)"; Return gives the built-in voice plus "Cloud voice failed (key rejected); ... Check your key in Voice settings."
9. Settings window: shrink it, everything stays reachable by scrolling; on a small display it fits the screen.

Latency probe (local, free, no key)
10. `SAYTHIS_PROBE=1 swift run SayThis 2>probe.txt` then run the fake-key step 8 and open `probe.txt`: expect `phrase_start`, `ws_open_returned` (and failure). Only names and milliseconds appear, never text or key.

Live, with the owner's own key (spends a little; owner-approved only)
11. Cloud sample at 1.0x, then 1.25x and 0.8x: audible speed change? If speed is ignored or the request errors, report it. Compare `probe.txt` marks (`phrase_start`, `ws_open_returned`, `events_sent`, `first_audio_delta`, `first_audio_scheduled`) to see whether the delay is connection setup, the model, or playback.
12. Not implemented, propose separately if marks show connection setup dominates: preconnecting, or a lower reasoning effort. Neither is verified for this model.

## 6. Beta4 candidate: Keychain prompt fix, Mac QA (count the prompts)

Setup: the Mac that already has the beta2/beta3 key saved. Do not delete or re-save the key.

1. Build and `swift run SayCoreCheck`: expect ALL PASS (new section covers no key reads for existence checks, one read for cloud use, no retry after denial).
2. Launch beta4 with cloud voice turned OFF. Click around: Speak, Stop, Mute, Preview, speed slider, Voice settings (open and close it several times), Paste button, menubar items. **Expected: zero Keychain prompts.**
3. Quit, relaunch with cloud voice previously ON (the setting persists). Open Voice settings. **Expected: zero prompts at launch and on opening settings.** The key row says "Key saved in your Keychain." (existence check only).
4. With cloud ON, first Return: **expected at most one prompt** (new build identity). Choose Allow or Always Allow. Then press Return 5 more times and use Play cloud sample: **expected no further prompts.** (Uses the owner's real key and a little credit; skip unless approved, and test the denial path below instead.)
5. Denial path: on a fresh launch, answer Deny on the prompt. Press Return 3 times. **Expected: no repeat prompts, built-in voice speaks, notice says cloud voice was skipped.** Open Voice settings: "Retry Keychain access" appears. Click it, press Return: one prompt again.
6. Stop and Mute while a prompt is showing, then dismiss it: the queued phrase must not speak afterwards.
7. In Keychain Access confirm the item `SayThis` / `openai-api-key` still exists and its Access Control was not changed to "all applications". Do not reveal the value.
8. `codesign -dv --verbose=2 "Say This.app" 2>&1 | grep -E "Identifier|Signature|CDHash"` on beta2 vs beta4: ad-hoc, different CDHash. That identity change is why one prompt after upgrading is normal.
9. Free fake-key regression: save `sk-proj-test123`, cloud on, Return: built-in voice plus "key rejected" notice, at most one prompt.

## 7. Patch 05 follow-up (race, no-interaction lookup, offline during a prompt)

Run after section 6. Everything here is unverified on a Mac until you do it.

1. `swift run SayCoreCheck`: expect ALL PASS, including the blocking-read race checks (save, delete and retry during a pending read) and the phrase-order checks.
2. Existence lookup with interaction disallowed: launch with cloud on, open and close Voice settings several times. Expected: zero prompts and "Key saved in your Keychain." If the Security call fails on your macOS version, report the status code shown (the app shows "Keychain error <n>").
3. Offline during a prompt: with a new build, press Return so the first-use prompt appears. Do NOT answer it. In Voice settings (or the menubar) turn cloud OFF, then type a phrase and press Return: the built-in voice must speak at once while the prompt is still open. Then answer the prompt: no cloud speech may follow, and the earlier waiting phrase should already have been spoken by the built-in voice.
4. Play sample (built-in) while a prompt is open: speaks at once.
5. Stop, then Mute, while a prompt is open and phrases are queued: after answering, nothing speaks.
6. Save a new key while a prompt is open for the old read (Save needs the field text): the new key stays in effect after the prompt is answered.
