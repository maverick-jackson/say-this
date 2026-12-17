import Foundation
import SayCore

private final class FakeKeychain: KeychainBackend, @unchecked Sendable {
    var stored: Data?
    var forced: Int32?
    var adds = 0
    var updates = 0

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
    func read() -> (Int32, Data?) {
        if let f = forced { return (f, nil) }
        guard let s = stored else { return (KeychainStatus.notFound, nil) }
        return (0, s)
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

    // xAI request shape and privacy
    do {
        let key = "xai-SECRET-KEY-VALUE"
        let req = XAISource.makeRequest(text: "Hello \"world\"", key: key, voice: "eve")
        let url = req.url!
        check("https only", url.scheme, "https")
        check("host", url.host, "api.grok.com")
        check("path", url.path, "/v1/tts")
        check("no query string", url.query, nil)
        check("method", req.httpMethod, "POST")
        check("auth header", req.value(forHTTPHeaderField: "Authorization"), "Bearer \(key)")
        checkTrue("key not in URL", !url.absoluteString.contains(key))
        let body = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any] ?? [:]
        check("body keys are only the documented fields", Set(body.keys), Set(["text", "voice_id", "language", "output_format"]))
        check("body text", body["text"] as? String, "Hello \"world\"")
        check("body voice", body["voice_id"] as? String, "eve")
        check("body language", body["language"] as? String, "auto")
        let fmt = body["output_format"] as? [String: Any] ?? [:]
        check("pcm codec", fmt["codec"] as? String, "pcm")
        check("24 kHz", fmt["sample_rate"] as? Int, 24000)
        checkTrue("body never contains the key", !(String(data: req.httpBody ?? Data(), encoding: .utf8) ?? "").contains(key))
        check("status 200 ok", XAISource.mapStatus(200), nil)
        check("status 401", XAISource.mapStatus(401), .unauthorized)
        check("status 403", XAISource.mapStatus(403), .unauthorized)
        check("status 402", XAISource.mapStatus(402), .paymentRequired)
        check("status 413", XAISource.mapStatus(413), .textTooLong)
        check("status 429", XAISource.mapStatus(429), .rateLimited)
        check("status 500", XAISource.mapStatus(500), .http(500))
        let cfg = CloudConfig(enabled: true, key: key)
        checkTrue("config description redacts key", !"\(cfg)".contains(key) && "\(cfg)".contains("<redacted>"))
        let errs: [CloudError] = [.unauthorized, .paymentRequired, .textTooLong, .rateLimited, .http(500), .timeout, .network, .badResponse, .emptyAudio]
        checkTrue("cloud error messages carry no key", !errs.contains { $0.message.contains(key) })
        checkTrue("default voice is offered", XAISource.voices.contains { $0.id == XAISource.defaultVoice })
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
        check("default cloud voice", d.cloudVoice, "eve")
        check("no local voice stored by default", d.localVoiceID, nil)
        check("default CloudConfig is off with no key", CloudConfig().enabled == false && CloudConfig().key == nil, true)
        d.cloudEnabled = true
        check("opt-in persists", SayDefaults(ud).cloudEnabled, true)
        ud.removePersistentDomain(forName: suite)
    }
}
