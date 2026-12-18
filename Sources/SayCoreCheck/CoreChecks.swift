import Foundation
import SayCore

private final class FakeKeychain: KeychainBackend, @unchecked Sendable {
    var stored: Data?
    var forced: Int32?
    var adds = 0
    var updates = 0
    var reads = 0
    var existsCalls = 0
    var existsStatus: Int32?
    /// When set, read() reports entry, then blocks until the gate is signalled (a pending prompt).
    var entered: DispatchSemaphore?
    var gate: DispatchSemaphore?

    func add(_ data: Data) -> Int32 {
        adds += 1
        if let f = forced { return f }
        stored = data
        return 0
    }
    func update(_ data: Data) -> Int32 {
        updates += 1
        if let f = forced { return f }
        guard stored != nil else { return KeychainStatus.notFound }
        stored = data
        return 0
    }
    func exists() -> Int32 {
        existsCalls += 1
        if let s = existsStatus { return s }
        return stored == nil ? KeychainStatus.notFound : 0
    }
    func read() -> (Int32, Data?) {
        reads += 1
        let result: (Int32, Data?)
        if let f = forced { result = (f, nil) }
        else if let s = stored { result = (0, s) }
        else { result = (KeychainStatus.notFound, nil) }
        entered?.signal()
        gate?.wait()
        return result
    }
    func remove() -> Int32 {
        if let f = forced { return f }
        guard stored != nil else { return KeychainStatus.notFound }
        stored = nil
        return 0
    }
}

private func readKey(_ s: SecretStore) -> String? {
    do { return try s.get() } catch { return "ERROR" }
}

func coreChecks() {
    // PCM decoding
    do {
        var d = PCM16Decoder()
        // 3 samples: 0, 32767, -32768 split mid-sample across two chunks
        let bytes: [UInt8] = [0x00, 0x00, 0xFF, 0x7F, 0x00, 0x80]
        let a = d.decode(Data(bytes[0..<3]))
        let b = d.decode(Data(bytes[3..<6]))
        check("pcm odd boundary sample count", a.count + b.count, 3)
        let all = a + b
        checkTrue("pcm values", all[0] == 0 && all[2] == -1.0 && all[1] < 1.0 && all[1] > 0.999)
        var e = PCM16Decoder()
        check("pcm empty chunk", e.decode(Data()).count, 0)
    }

    // Voice catalog
    do {
        let v = [
            VoiceInfo(id: "a", name: "Alex", language: "en-US", quality: .standard),
            VoiceInfo(id: "b", name: "Zoe", language: "en-US", quality: .premium),
            VoiceInfo(id: "c", name: "Ava", language: "en-US", quality: .enhanced),
            VoiceInfo(id: "d", name: "Anna", language: "de-DE", quality: .premium),
            VoiceInfo(id: "e", name: "Bob", language: "en_GB", quality: .enhanced),
        ]
        let s = VoiceCatalog.sorted(v, languageCode: "en").map { $0.id }
        check("voices sorted: language, quality, name", s, ["b", "c", "e", "a", "d"])
        check("best default is premium for language", VoiceCatalog.bestDefault(v, languageCode: "en")?.id, "b")
        check("best default ignores other language", VoiceCatalog.bestDefault(v, languageCode: "fr")?.id, nil)
        let plain = [VoiceInfo(id: "a", name: "Alex", language: "en-US", quality: .standard)]
        check("no default pick when only standard quality", VoiceCatalog.bestDefault(plain, languageCode: "en")?.id, nil)
        check("voice label", v[1].label, "Zoe (en-US) - Premium")
    }

    // Keychain logic and error paths
    do {
        let fk = FakeKeychain()
        let store = KeychainSecretStore(backend: fk)
        check("get when empty is nil", readKey(store), nil)
        try? store.set("  sk-test-123  ")
        check("first set adds", fk.adds, 1)
        check("get returns trimmed key", readKey(store), "sk-test-123")
        try? store.set("sk-test-456")
        check("second set updates, no second add", fk.adds, 1)
        check("get after update", readKey(store), "sk-test-456")
        try? store.delete()
        check("delete removes", readKey(store), nil)
        check("delete missing is not an error", (try? store.delete()) != nil, true)

        var empty: SecretStoreError?
        do { try store.set("   ") } catch { empty = error as? SecretStoreError }
        check("empty key rejected", empty, .emptyKey)

        let bad = FakeKeychain()
        let badStore = KeychainSecretStore(backend: bad)
        bad.forced = KeychainStatus.authFailed
        var err: SecretStoreError?
        do { try badStore.set("k") } catch { err = error as? SecretStoreError }
        check("set denied maps to accessDenied", err, .accessDenied)
        err = nil
        do { _ = try badStore.get() } catch { err = error as? SecretStoreError }
        check("get denied maps to accessDenied", err, .accessDenied)
        bad.forced = KeychainStatus.interactionNotAllowed
        err = nil
        do { _ = try badStore.get() } catch { err = error as? SecretStoreError }
        check("locked keychain maps", err, .interactionNotAllowed)
        bad.forced = -99999
        err = nil
        do { try badStore.delete() } catch { err = error as? SecretStoreError }
        check("unknown status surfaces", err, .unexpected(-99999))
        bad.forced = KeychainStatus.userCanceled
        err = nil
        do { try badStore.set("k") } catch { err = error as? SecretStoreError }
        check("user cancel maps to accessDenied", err, .accessDenied)
        let msgs = [SecretStoreError.emptyKey, .accessDenied, .interactionNotAllowed, .unexpected(5)].map { $0.message }
        checkTrue("keychain messages never contain key", !msgs.contains { $0.contains("sk-test") })
    }

    // Keychain prompting: offline never reads, cloud reads once, denial is not retried
    do {
        let fakeKey = "sk-proj-test-cache"
        func seeded() -> (FakeKeychain, KeychainSecretStore) {
            let fk = FakeKeychain()
            fk.stored = Data(fakeKey.utf8)
            return (fk, KeychainSecretStore(backend: fk))
        }

        // offline and ordinary UI: launch and Voice settings only ask whether a key exists
        let (fk1, st1) = seeded()
        let c1 = KeyCache(store: st1)
        for _ in 0..<5 { _ = try? c1.hasKey() }
        check("existence checks never read key data", fk1.reads, 0)
        check("existence checks counted", fk1.existsCalls, 5)
        check("no key in memory without cloud use", c1.cachedKey, nil)
        check("state stays unknown offline", c1.currentState, .unknown)
        fk1.forced = KeychainStatus.authFailed
        check("existence still answers when key access would be denied", (try? c1.hasKey()) ?? false, true)
        check("still zero key reads", fk1.reads, 0)

        // first cloud use: one read, then memory
        let (fk2, st2) = seeded()
        let c2 = KeyCache(store: st2)
        for _ in 0..<3 { _ = c2.loadIfNeeded() }
        check("first cloud use reads once", fk2.reads, 1)
        check("key now cached", c2.cachedKey, fakeKey)
        check("state loaded", c2.currentState, .loaded)
        checkTrue("state description holds no key", !"\(c2.currentState)".contains("sk-"))

        // concurrent first uses still read once
        let (fk3, st3) = seeded()
        let c3 = KeyCache(store: st3)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in _ = c3.loadIfNeeded() }
        check("concurrent cloud phrases read once", fk3.reads, 1)

        // denial is remembered (no prompt per phrase), recovery needs an explicit retry
        let (fk4, st4) = seeded()
        fk4.forced = KeychainStatus.authFailed
        let c4 = KeyCache(store: st4)
        for _ in 0..<4 { _ = c4.loadIfNeeded() }
        check("denied: one attempt, not one per phrase", fk4.reads, 1)
        check("denied state", c4.currentState, .denied(.accessDenied))
        check("denied: no key in memory", c4.cachedKey, nil)
        fk4.forced = nil
        _ = c4.loadIfNeeded()
        check("no automatic retry after denial", fk4.reads, 1)
        c4.retry()
        check("retry alone does not read", fk4.reads, 1)
        _ = c4.loadIfNeeded()
        check("one more read after retry", fk4.reads, 2)
        check("recovered", c4.cachedKey, fakeKey)

        // missing item is remembered too; saving does not need a read
        let fk5 = FakeKeychain()
        let c5 = KeyCache(store: KeychainSecretStore(backend: fk5))
        _ = c5.loadIfNeeded(); _ = c5.loadIfNeeded()
        check("missing: one read", fk5.reads, 1)
        check("missing state", c5.currentState, .missing)
        c5.didSave("  " + fakeKey + " ")
        check("save caches trimmed key without a read", c5.cachedKey, fakeKey)
        check("still one read", fk5.reads, 1)
        c5.didDelete()
        check("delete clears memory", c5.cachedKey, nil)

        // existence mapping
        let fk6 = FakeKeychain()
        let st6 = KeychainSecretStore(backend: fk6)
        check("exists false when absent", (try? st6.exists()) ?? true, false)
        fk6.stored = Data("x".utf8)
        check("exists true when present", (try? st6.exists()) ?? false, true)
        fk6.existsStatus = KeychainStatus.interactionNotAllowed
        check("exists true when item needs interaction", (try? st6.exists()) ?? false, true)
        fk6.existsStatus = -99999
        var existsErr: SecretStoreError?
        do { _ = try st6.exists() } catch { existsErr = error as? SecretStoreError }
        check("exists surfaces unexpected status", existsErr, .unexpected(-99999))
        check("existence checks never read data", fk6.reads, 0)

        // presence mapping keeps "needs interaction" distinct from absent and from failure
        let fk7 = FakeKeychain()
        let st7 = KeychainSecretStore(backend: fk7)
        check("presence absent", (try? st7.presence()) ?? .present, .absent)
        fk7.stored = Data("x".utf8)
        check("presence present", (try? st7.presence()) ?? .absent, .present)
        fk7.existsStatus = KeychainStatus.interactionNotAllowed
        check("presence needs interaction", (try? st7.presence()) ?? .absent, .presentNeedsInteraction)
        fk7.existsStatus = KeychainStatus.authFailed
        var presErr: SecretStoreError?
        do { _ = try st7.presence() } catch { presErr = error as? SecretStoreError }
        check("presence failure is not mistaken for absent", presErr, .accessDenied)

        // a pending Keychain prompt must not let a stale result overwrite a newer save, delete or retry
        func race(_ name: String, _ during: (KeyCache) -> Void, key wantKey: String?, state wantState: KeyCache.State) {
            let fk = FakeKeychain()
            fk.stored = Data("sk-proj-OLD".utf8)
            fk.entered = DispatchSemaphore(value: 0)
            fk.gate = DispatchSemaphore(value: 0)
            let cache = KeyCache(store: KeychainSecretStore(backend: fk))
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global().async { _ = cache.loadIfNeeded(); done.signal() }
            let started = fk.entered!.wait(timeout: .now() + 5) == .success
            checkTrue(name + ": read started", started)
            during(cache)
            fk.gate!.signal()
            checkTrue(name + ": read finished", done.wait(timeout: .now() + 5) == .success)
            check(name + ": key", cache.cachedKey, wantKey)
            check(name + ": state", cache.currentState, wantState)
        }
        race("save during prompt", { $0.didSave("sk-proj-NEW") }, key: "sk-proj-NEW", state: .loaded)
        race("delete during prompt", { $0.didDelete() }, key: nil, state: .missing)
        race("retry during prompt", { $0.retry() }, key: nil, state: .unknown)
        race("no race", { _ in }, key: "sk-proj-OLD", state: .loaded)

        // after retry during a prompt, the next load reads fresh
        let fkR = FakeKeychain()
        fkR.stored = Data("sk-proj-OLD".utf8)
        fkR.entered = DispatchSemaphore(value: 0)
        fkR.gate = DispatchSemaphore(value: 0)
        let cR = KeyCache(store: KeychainSecretStore(backend: fkR))
        let doneR = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { _ = cR.loadIfNeeded(); doneR.signal() }
        _ = fkR.entered!.wait(timeout: .now() + 5)
        cR.retry()
        fkR.gate!.signal()
        _ = doneR.wait(timeout: .now() + 5)
        fkR.gate = nil
        _ = cR.loadIfNeeded()
        check("fresh read after retry", fkR.reads, 2)
        check("fresh key after retry", cR.cachedKey, "sk-proj-OLD")
    }

    // Phrase ordering while a cloud phrase waits on the Keychain
    do {
        typealias R = PhraseGate.Released
        var g = PhraseGate()
        check("ready phrase releases at once", g.add("a", route: .auto, needsKey: false).released, [R(phrase: "a", route: .auto)])

        let first = g.add("cloud one", route: .auto, needsKey: true)
        check("waiting phrase holds", first.released, [])
        let second = g.add("two", route: .auto, needsKey: false)
        check("later phrase keeps order behind the waiting one", second.released, [])
        check("key ready releases both in order", g.markReady(first.id),
              [R(phrase: "cloud one", route: .auto), R(phrase: "two", route: .auto)])
        check("late duplicate result releases nothing", g.markReady(first.id), [])

        var h = PhraseGate()
        let w = h.add("pending cloud", route: .auto, needsKey: true)
        _ = h.add("next", route: .auto, needsKey: false)
        check("cloud off: waiting phrases go to the built-in voice, in order", h.switchWaitingToLocal(),
              [R(phrase: "pending cloud", route: .localOnly), R(phrase: "next", route: .localOnly)])
        check("stale cloud result after switch is dropped", h.markReady(w.id), [])
        check("nothing waiting", h.waitingCount, 0)

        var k = PhraseGate()
        let p = k.add("will be stopped", route: .auto, needsKey: true)
        _ = k.add("also stopped", route: .auto, needsKey: false)
        k.clear()
        check("Stop drops waiting phrases", k.waitingCount, 0)
        check("result after Stop releases nothing", k.markReady(p.id), [])
        check("gate works after Stop", k.add("fresh", route: .auto, needsKey: false).released, [R(phrase: "fresh", route: .auto)])
    }

    // Shared cloud error mapping and privacy
    do {
        let key = "sk-SECRET-KEY-VALUE"
        check("status 200 ok", CloudError.fromStatus(200), nil)
        check("status 401", CloudError.fromStatus(401), .unauthorized)
        check("status 403", CloudError.fromStatus(403), .unauthorized)
        check("status 402", CloudError.fromStatus(402), .paymentRequired)
        check("status 429", CloudError.fromStatus(429), .rateLimited)
        check("status 500", CloudError.fromStatus(500), .http(500))
        let cfg = CloudConfig(enabled: true, key: key)
        checkTrue("config description redacts key", !"\(cfg)".contains(key) && "\(cfg)".contains("<redacted>"))
        let errs: [CloudError] = [.unauthorized, .paymentRequired, .textTooLong, .rateLimited, .http(500), .timeout, .network, .badResponse, .emptyAudio]
        checkTrue("cloud error messages carry no key", !errs.contains { $0.message.contains(key) })
        checkTrue("default voice is offered", OpenAISource.voices.contains { $0.id == OpenAISource.defaultVoice })
        check("model", OpenAISource.model, "gpt-realtime-2.1-mini")
        check("endpoint", OpenAISource.endpoint, "wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1-mini")
        checkTrue("endpoint has no key", !OpenAISource.endpoint.contains("sk-"))
    }

    // Speed
    do {
        check("speed default", SpeechSpeed.standard, 1.0)
        check("clamp low", SpeechSpeed.clamp(0.1), 0.8)
        check("clamp high", SpeechSpeed.clamp(9), 1.25)
        check("clamp keeps normal", SpeechSpeed.clamp(1.0), 1.0)
        check("clamp NaN", SpeechSpeed.clamp(Double.nan), 1.0)
        check("clamp rounds", SpeechSpeed.clamp(1.0500000001), 1.05)
        check("local rate at 1.0 is the system default", SpeechSpeed.localRate(1.0), 0.5)
        checkTrue("local rate is slower below 1 and faster above", SpeechSpeed.localRate(0.8) < 0.5 && SpeechSpeed.localRate(1.25) > 0.5)
        checkTrue("local rate stays inside 0 to 1", SpeechSpeed.localRate(0.8) > 0 && SpeechSpeed.localRate(1.25) < 1)
        check("label", SpeechSpeed.label(1.25), "1.25x")
        let suite = "say.check.speed.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suite)!
        let d = SayDefaults(ud)
        check("speed defaults to 1.0", d.speed, 1.0)
        d.speed = 1.2
        check("speed persists", SayDefaults(ud).speed, 1.2)
        d.speed = 5
        check("stored speed is clamped", SayDefaults(ud).speed, 1.25)
        check("config default speed", CloudConfig().speed, 1.0)
        ud.removePersistentDomain(forName: suite)
    }

    // Sanitizer
    do {
        let nl = String(Unicode.Scalar(0x0a)!)
        let tab = String(Unicode.Scalar(0x09)!)
        let zw = String(Unicode.Scalar(0x200b)!)
        let bidi = String(Unicode.Scalar(0x202e)!)
        let nul = String(Unicode.Scalar(0x00)!)
        let eacute = String(Unicode.Scalar(0xe9)!)
        let han = String(Unicode.Scalar(0x4f60)!)
        check("sanitize collapses whitespace", TextSanitizer.clean("  Hello   " + nl + tab + " world  "), "Hello world")
        check("sanitize strips zero-width, bidi, NUL", TextSanitizer.clean("He" + zw + "llo" + bidi + " wor" + nul + "ld"), "Hello world")
        check("sanitize keeps non-ASCII text", TextSanitizer.clean("Caf" + eacute + " " + han), "Caf" + eacute + " " + han)
        check("sanitize empty", TextSanitizer.clean(" " + nl + " "), "")
    }

    // Privacy defaults
    do {
        let suite = "say.check.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suite)!
        let d = SayDefaults(ud)
        check("cloud off by default", d.cloudEnabled, false)
        check("default cloud voice", d.cloudVoice, "marin")
        check("no local voice stored by default", d.localVoiceID, nil)
        check("default CloudConfig is off with no key", CloudConfig().enabled == false && CloudConfig().key == nil, true)
        d.cloudEnabled = true
        check("opt-in persists", SayDefaults(ud).cloudEnabled, true)
        ud.removePersistentDomain(forName: suite)
    }
}
