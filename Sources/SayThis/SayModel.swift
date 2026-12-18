import Foundation
import SayCore

/// Pause (seconds) with no edits before preview mode speaks a stable phrase.
let previewPauseSeconds = 0.6
let sampleText = "This is a sample of the selected voice."

private final class ConfigBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = CloudConfig()
    func get() -> CloudConfig { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: CloudConfig) { lock.lock(); value = v; lock.unlock() }
}

private enum Command {
    case say(String, Route)
    case stop
    case mute(Bool)
}

final class SayModel: ObservableObject {
    private let defaults = SayDefaults()
    private let keyStore: KeychainSecretStore
    private let keys: KeyCache
    private let sayQueue = DispatchQueue(label: "say-this.say")
    /// Main thread only. Orders phrases while a cloud phrase may wait on the Keychain.
    private var gate = PhraseGate()
    private let box = ConfigBox()
    private let localSpeaker = LocalSpeakerAV()
    private let commands: AsyncStream<Command>.Continuation
    private var chunker = PhraseChunker()
    private var pauseTimer: DispatchWorkItem?
    private var burstStart: Date?

    @Published var text = "" {
        didSet { if text != oldValue { textChanged() } }
    }
    @Published var preview = false {
        didSet { if !preview { pauseTimer?.cancel() } }
    }
    @Published var muted = false {
        didSet {
            commands.yield(.mute(muted))
            if muted { gate.clear(); pauseTimer?.cancel(); chunker.skip(text) }
        }
    }
    /// 1.0 is normal. Applies to the built-in voice and the OpenAI cloud voice.
    @Published var speed: Double = SpeechSpeed.standard {
        didSet {
            let c = SpeechSpeed.clamp(speed)
            if c != speed { speed = c; return }
            applySpeed()
        }
    }
    @Published var speaking = false
    /// Bumped whenever the panel is shown so the text field takes focus again.
    @Published var focusTick = 0
    @Published var lastLatencyMs: Int?
    @Published var notice: String?

    @Published var voices: [VoiceInfo] = []
    /// Empty string means automatic (best installed Enhanced/Premium, else system default).
    @Published var localVoiceID: String = "" {
        didSet { applyLocalVoice() }
    }
    @Published private(set) var cloudEnabled = false
    @Published var cloudVoice: String = OpenAISource.defaultVoice {
        didSet { defaults.cloudVoice = cloudVoice; updateBox() }
    }
    @Published private(set) var hasKey = false
    @Published var keyMessage = ""
    /// True after macOS refused or cancelled Keychain access for the cloud key.
    @Published var keychainDenied = false

    init() {
        let store = KeychainSecretStore(backend: SecItemBackend())
        keyStore = store
        keys = KeyCache(store: store)
        var cont: AsyncStream<Command>.Continuation!
        let stream = AsyncStream<Command> { cont = $0 }
        commands = cont
        let box = self.box
        let coordinator = SpeechCoordinator(
            local: localSpeaker,
            sink: PCMPlayer(),
            source: OpenAISource(),
            config: { box.get() },
            onEvent: { [weak self] e in DispatchQueue.main.async { self?.handle(e) } }
        )
        Task {
            for await c in stream {
                switch c {
                case .say(let t, let r): await coordinator.enqueue(t, route: r)
                case .stop: await coordinator.stop()
                case .mute(let m): await coordinator.setMuted(m)
                }
            }
        }
        reloadVoices()
        localVoiceID = defaults.localVoiceID ?? ""
        cloudVoice = defaults.cloudVoice
        applyLocalVoice()
        speed = defaults.speed
        applySpeed()
        if defaults.cloudEnabled {
            // Existence only: never reads the key at launch, so no Keychain prompt.
            do {
                hasKey = try keys.hasKey()
                cloudEnabled = hasKey
                if !hasKey { defaults.cloudEnabled = false }
            } catch let e as SecretStoreError {
                notice = "Cloud voice off: \(e.message)"
            } catch {
                notice = "Cloud voice off: Keychain unavailable."
            }
        }
        updateBox()
    }

    // MARK: speaking

    func submit() {
        pauseTimer?.cancel()
        for p in chunker.flush(text) { say(p) }
        text = ""
    }

    func stop() {
        pauseTimer?.cancel()
        chunker.skip(text)
        gate.clear()
        commands.yield(.stop)
    }

    private func say(_ phrase: String, route: Route = .auto) {
        guard !muted else { return }
        notice = nil
        if burstStart == nil { burstStart = Date() }
        speaking = true
        // The Keychain is read only for a cloud phrase whose key is not in memory yet. Built-in and
        // explicit built-in phrases never wait on it. While a Keychain prompt is open, later phrases
        // keep their order behind it; Stop and Mute drop them, and turning cloud off releases them
        // to the built-in voice.
        if route == .localOnly {
            commands.yield(.say(phrase, route))
            return
        }
        let needsKey = cloudEnabled && hasKey && keys.cachedKey == nil
        let (id, released) = gate.add(phrase, route: route, needsKey: needsKey)
        release(released)
        guard needsKey else { return }
        sayQueue.async { [weak self] in
            guard let self = self else { return }
            var denied: SecretStoreError?
            if case .denied(let e) = self.keys.loadIfNeeded() { denied = e }
            DispatchQueue.main.async {
                let ready = self.gate.markReady(id)
                guard !ready.isEmpty else { return }
                if let e = denied, case .denied = self.keys.currentState {
                    self.keychainDenied = true
                    self.notice = "Cloud voice skipped: \(e.message) Used the built-in voice. Retry in Voice settings."
                }
                self.updateBox()
                self.release(ready)
            }
        }
    }

    private func release(_ phrases: [PhraseGate.Released]) {
        for p in phrases { commands.yield(.say(p.phrase, p.route)) }
    }

    private func textChanged() {
        guard preview else { return }
        for p in chunker.update(text) { say(p) }
        pauseTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.preview else { return }
            for p in self.chunker.stable(self.text) { self.say(p) }
        }
        pauseTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + previewPauseSeconds, execute: item)
    }

    private func handle(_ e: SpeechEvent) {
        switch e {
        case .audioStarted:
            if let s = burstStart {
                lastLatencyMs = Int(Date().timeIntervalSince(s) * 1000)
                burstStart = nil
            }
        case .idle:
            speaking = false
            burstStart = nil
        case .cloudFellBack(let why):
            notice = "Cloud voice failed (\(why)); used the built-in voice." + Self.hint(for: why)
        case .cloudCutOff(let why):
            notice = "Cloud voice cut off (\(why)); not repeated."
        }
    }

    private static func hint(for why: String) -> String {
        switch why {
        case "key rejected": return " Check your key in Voice settings."
        case "account out of credit": return " Check your OpenAI billing."
        case "timed out", "network error": return " Check your connection."
        case "rate limited": return " Try again shortly."
        default: return ""
        }
    }

    // MARK: voices

    func reloadVoices() { voices = SystemVoices.installed() }

    func playLocalSample() { say(sampleText, route: .localOnly) }

    func playCloudSample() {
        guard cloudEnabled else { return }
        say(sampleText)
    }

    private func applySpeed() {
        defaults.speed = speed
        let s = speed
        DispatchQueue.main.async { self.localSpeaker.speed = s }
        updateBox()
    }

    private func applyLocalVoice() {
        defaults.localVoiceID = localVoiceID.isEmpty ? nil : localVoiceID
        let auto = VoiceCatalog.bestDefault(voices, languageCode: SystemVoices.languageCode)?.id
        let id = localVoiceID.isEmpty ? auto : localVoiceID
        DispatchQueue.main.async { self.localSpeaker.voiceID = id }
    }

    // MARK: cloud (opt-in, bring your own key)

    /// Existence check only (attributes, no key data), so opening Voice settings never prompts.
    func refreshKeyState() {
        do {
            hasKey = try keys.hasKey()
            keyMessage = hasKey ? "Key saved in your Keychain." : "No key saved."
            if !hasKey && cloudEnabled { setCloudEnabled(false) }
        } catch let e as SecretStoreError {
            keyMessage = e.message
        } catch {
            keyMessage = "Keychain unavailable."
        }
        updateBox()
    }

    func saveKey(_ raw: String) {
        do {
            try keyStore.set(raw)
            keys.didSave(raw)
            keychainDenied = false
            hasKey = true
            keyMessage = "Saved to your Keychain. Turn on the cloud toggle to use it."
        } catch let e as SecretStoreError {
            keyMessage = e.message
        } catch {
            keyMessage = "Keychain unavailable."
        }
        updateBox()
    }

    func removeKey() {
        do {
            try keyStore.delete()
            keys.didDelete()
            hasKey = false
            setCloudEnabled(false)
            keyMessage = "Key removed."
        } catch let e as SecretStoreError {
            keyMessage = e.message
        } catch {
            keyMessage = "Keychain unavailable."
        }
    }

    func setCloudEnabled(_ on: Bool) {
        if on && !hasKey {
            keyMessage = "Save a key first."
            return
        }
        if on, case .denied = keys.currentState { keys.retry(); keychainDenied = false }
        cloudEnabled = on
        defaults.cloudEnabled = on
        updateBox()
        // Cloud off: do not leave built-in speech waiting behind a pending Keychain prompt.
        if !on { release(gate.switchWaitingToLocal()) }
    }

    /// The user asked to try Keychain access again (one more read on the next cloud phrase).
    func retryKeychain() {
        keys.retry()
        keychainDenied = false
        keyMessage = "Will ask the Keychain again the next time cloud voice speaks."
    }

    private func updateBox() {
        box.set(CloudConfig(enabled: cloudEnabled && hasKey, key: keys.cachedKey, voice: cloudVoice, speed: speed))
    }
}
