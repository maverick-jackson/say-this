import Foundation
import SayCore

/// Scripted fake of the Realtime WebSocket. Records what is sent and which key was offered.
private final class MockTransport: RealtimeTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [String]
    private let hangWhenEmpty: Bool
    private var waiter: CheckedContinuation<String, Error>?
    private(set) var sent: [String] = []
    private(set) var openedURL: URL?
    private(set) var offeredKey: String?
    private(set) var closed = false
    var failHandshakeStatus: Int?
    var firstDelayMs = 0
    private var delayed = false

    init(script: [String], hangWhenEmpty: Bool = false) {
        self.script = script
        self.hangWhenEmpty = hangWhenEmpty
    }

    var httpStatus: Int? { failHandshakeStatus }

    func open(url: URL, key: String) async throws {
        lock.lock(); openedURL = url; offeredKey = key; lock.unlock()
        if failHandshakeStatus != nil { throw URLError(.badServerResponse) }
    }

    func send(_ text: String) async throws {
        lock.lock(); sent.append(text); lock.unlock()
    }

    func receive() async throws -> String {
        lock.lock()
        let wait = (!delayed && firstDelayMs > 0) ? firstDelayMs : 0
        delayed = true
        lock.unlock()
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000) }
        lock.lock()
        if closed { lock.unlock(); throw URLError(.cancelled) }
        if !script.isEmpty {
            let m = script.removeFirst()
            lock.unlock()
            return m
        }
        lock.unlock()
        if !hangWhenEmpty { throw URLError(.networkConnectionLost) }
        return try await withCheckedThrowingContinuation { c in
            lock.lock()
            if closed { lock.unlock(); c.resume(throwing: URLError(.cancelled)); return }
            waiter = c
            lock.unlock()
        }
    }

    func close() {
        lock.lock()
        closed = true
        let w = waiter
        waiter = nil
        lock.unlock()
        w?.resume(throwing: URLError(.cancelled))
    }

    var wasClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }
}

private func audioEvent(_ bytes: [UInt8]) -> String {
    let b64 = Data(bytes).base64EncodedString()
    return "{\"type\":\"response.output_audio.delta\",\"delta\":\"\(b64)\",\"item_id\":\"i\"}"
}

private let doneOK = "{\"type\":\"response.done\",\"response\":{\"status\":\"completed\"}}"

private func collect(_ source: OpenAISource, text: String = "Hello there", key: String = "sk-test-KEY") async -> (Data, CloudError?) {
    var data = Data()
    do {
        for try await chunk in source.stream(text: text, key: key, voice: "marin", speed: 1.0) { data.append(chunk) }
        return (data, nil)
    } catch let e as CloudError {
        return (data, e)
    } catch {
        return (data, .network)
    }
}

func realtimeChecks() async {
    // Speed in the Realtime session.update, and probe marks around a delayed first audio chunk
    do {
        func speedOf(_ ev: [String]) -> Any? {
            let u = (try? JSONSerialization.jsonObject(with: Data(ev[0].utf8))) as? [String: Any] ?? [:]
            let s = u["session"] as? [String: Any] ?? [:]
            let a = s["audio"] as? [String: Any] ?? [:]
            return (a["output"] as? [String: Any])?["speed"]
        }
        checkTrue("normal speed sends no speed field", speedOf(RealtimeProtocol.clientEvents(text: "a", voice: "marin")) == nil)
        checkTrue("1.0 sends no speed field", speedOf(RealtimeProtocol.clientEvents(text: "a", voice: "marin", speed: 1.0)) == nil)
        check("1.25 is sent", speedOf(RealtimeProtocol.clientEvents(text: "a", voice: "marin", speed: 1.25)) as? Double, 1.25)
        check("0.8 is sent", speedOf(RealtimeProtocol.clientEvents(text: "a", voice: "marin", speed: 0.8)) as? Double, 0.8)
        check("too fast is clamped", speedOf(RealtimeProtocol.clientEvents(text: "a", voice: "marin", speed: 3.0)) as? Double, 1.25)
        check("too slow is clamped", speedOf(RealtimeProtocol.clientEvents(text: "a", voice: "marin", speed: 0.1)) as? Double, 0.8)

        let m = MockTransport(script: [audioEvent([1, 2]), doneOK])
        m.firstDelayMs = 150
        Probe.shared.reset()
        var data = Data()
        do {
            for try await c in OpenAISource(transportFactory: { m }).stream(text: "Hello", key: "sk-test-KEY", voice: "marin", speed: 1.25) { data.append(c) }
        } catch {}
        check("audio arrived at 1.25x", data, Data([1, 2]))
        let sent = m.sent.first ?? ""
        checkTrue("session.update carried the speed", sent.contains("\"speed\":1.25"))
        let names = Probe.shared.snapshot.map { $0.name }
        check("probe marks in order", names, ["ws_open_returned", "events_sent", "first_audio_delta", "response_done"])
        let firstMs = Probe.shared.snapshot.first { $0.name == "first_audio_delta" }?.ms ?? 0
        checkTrue("probe sees the fake server delay", firstMs >= 100)
        checkTrue("probe holds no text or key", !"\(Probe.shared.snapshot)".contains("Hello") && !"\(Probe.shared.snapshot)".contains("sk-"))
    }

    // Client events: what is sent, in order, and that it is TTS-only
    do {
        let events = RealtimeProtocol.clientEvents(text: "Hello \"there\"", voice: "cedar")
        check("three client events", events.count, 3)
        func obj(_ s: String) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]
        }
        let u = obj(events[0]), i = obj(events[1]), r = obj(events[2])
        check("1 session.update", u["type"] as? String, "session.update")
        let s = u["session"] as? [String: Any] ?? [:]
        check("session type realtime", s["type"] as? String, "realtime")
        check("audio only output", s["output_modalities"] as? [String], ["audio"])
        check("no tools", (s["tools"] as? [Any])?.count, 0)
        check("tool_choice none", s["tool_choice"] as? String, "none")
        let audio = s["audio"] as? [String: Any] ?? [:]
        let input = audio["input"] as? [String: Any] ?? [:]
        checkTrue("turn detection off, no mic input config", input["turn_detection"] is NSNull && input.count == 1)
        let output = audio["output"] as? [String: Any] ?? [:]
        check("voice", output["voice"] as? String, "cedar")
        let fmt = output["format"] as? [String: Any] ?? [:]
        check("pcm", fmt["type"] as? String, "audio/pcm")
        check("24k", fmt["rate"] as? Int, 24000)
        check("2 conversation.item.create", i["type"] as? String, "conversation.item.create")
        let item = i["item"] as? [String: Any] ?? [:]
        check("item is a user message", item["role"] as? String, "user")
        let content = (item["content"] as? [[String: Any]]) ?? []
        check("text sent verbatim", content.first?["text"] as? String, "Hello \"there\"")
        check("content type", content.first?["type"] as? String, "input_text")
        check("3 response.create", r["type"] as? String, "response.create")
        let resp = r["response"] as? [String: Any] ?? [:]
        check("response audio only", resp["output_modalities"] as? [String], ["audio"])
        check("response no tools", resp["tool_choice"] as? String, "none")
        checkTrue("verbatim instruction, short", (resp["instructions"] as? String)?.contains("word for word") == true
                  && (resp["instructions"] as? String)?.count ?? 999 < 200)
        checkTrue("no key in any client event", !events.joined().contains("sk-"))
        checkTrue("no audio input events", !events.joined().contains("input_audio_buffer"))
    }

    // Parsing
    do {
        check("audio delta decodes", RealtimeProtocol.parse(audioEvent([1, 2, 3, 4])), .audio(Data([1, 2, 3, 4])))
        check("bad base64 is failure", RealtimeProtocol.parse("{\"type\":\"response.output_audio.delta\",\"delta\":\"!!!\"}"), .failure(.badResponse))
        check("done completed", RealtimeProtocol.parse(doneOK), .done)
        check("done cancelled is failure", RealtimeProtocol.parse("{\"type\":\"response.done\",\"response\":{\"status\":\"cancelled\"}}"), .failure(.badResponse))
        check("done failed maps code", RealtimeProtocol.parse("{\"type\":\"response.done\",\"response\":{\"status\":\"failed\",\"status_details\":{\"error\":{\"code\":\"insufficient_quota\"}}}}"), .failure(.paymentRequired))
        check("error event maps key error", RealtimeProtocol.parse("{\"type\":\"error\",\"error\":{\"code\":\"invalid_api_key\",\"message\":\"Incorrect API key provided: sk-SECRET\"}}"), .failure(.unauthorized))
        check("unknown error code", RealtimeProtocol.parse("{\"type\":\"error\",\"error\":{\"code\":\"weird\"}}"), .failure(.badResponse))
        check("unrelated event ignored", RealtimeProtocol.parse("{\"type\":\"session.created\"}"), .other)
        check("garbage ignored", RealtimeProtocol.parse("not json"), .other)
    }

    // Stream: success
    do {
        let m = MockTransport(script: ["{\"type\":\"session.created\"}", audioEvent([1, 2]), audioEvent([3, 4, 5, 6]), doneOK])
        let (data, err) = await collect(OpenAISource(transportFactory: { m }))
        check("stream returns all audio bytes", data, Data([1, 2, 3, 4, 5, 6]))
        check("no error", err, nil)
        check("sent three events", m.sent.count, 3)
        check("url is the realtime endpoint", m.openedURL?.absoluteString, OpenAISource.endpoint)
        check("key only offered through the header argument", m.offeredKey, "sk-test-KEY")
        checkTrue("key never in the URL or any sent event", !(m.openedURL?.absoluteString ?? "").contains("sk-test") && !m.sent.joined().contains("sk-test"))
        checkTrue("socket closed after done", m.wasClosed)
    }
    // Stream: key error event, message never surfaced
    do {
        let m = MockTransport(script: ["{\"type\":\"error\",\"error\":{\"code\":\"invalid_api_key\",\"message\":\"Incorrect API key provided: sk-test-KEY\"}}"])
        let (_, err) = await collect(OpenAISource(transportFactory: { m }))
        check("key error maps", err, .unauthorized)
        checkTrue("error text has no key", !(err?.message ?? "").contains("sk-"))
    }
    // Stream: handshake 401
    do {
        let m = MockTransport(script: [])
        m.failHandshakeStatus = 401
        let (_, err) = await collect(OpenAISource(transportFactory: { m }))
        check("handshake 401 maps to unauthorized", err, .unauthorized)
        checkTrue("socket closed after handshake failure", m.wasClosed)
    }
    // Stream: connection drops after partial audio
    do {
        let m = MockTransport(script: [audioEvent([1, 2])])
        let (data, err) = await collect(OpenAISource(transportFactory: { m }))
        check("partial audio kept", data, Data([1, 2]))
        check("drop is a network error", err, .network)
    }

    // Through the coordinator: real cancellation, timeout, fallback and no-replay on the real source
    let events = RealtimeLog()
    do {
        let m = MockTransport(script: [audioEvent([1, 2, 3, 4]), audioEvent([5, 6])], hangWhenEmpty: true)
        let c = makeCoordinator(OpenAISource(transportFactory: { m }), events: events)
        await c.enqueue("Hello there")
        let ok = await within(5) { await c.waitUntilIdle() }
        checkTrue("stall after audio ends in bound", ok)
        check("audio played before stall", events.played, 3)
        check("no replay after partial audio", events.spoken, [])
        checkTrue("stalled socket was closed", m.wasClosed)
    }
    do {
        let ev = RealtimeLog()
        let m = MockTransport(script: [], hangWhenEmpty: true)
        let c = makeCoordinator(OpenAISource(transportFactory: { m }), events: ev)
        await c.enqueue("Hello there")
        let ok = await within(5) { await c.waitUntilIdle() }
        checkTrue("no first audio ends in bound", ok)
        check("falls back to system voice once", ev.spoken, ["Hello there"])
        checkTrue("socket closed on timeout", m.wasClosed)
    }
    do {
        let ev = RealtimeLog()
        let m = MockTransport(script: [audioEvent([1, 2])], hangWhenEmpty: true)
        let c = makeCoordinator(OpenAISource(transportFactory: { m }), events: ev, timeouts: Timeouts(firstChunk: 5, idle: 5, total: 20))
        await c.enqueue("Hello there")
        try? await Task.sleep(nanoseconds: 200_000_000)
        await c.stop()
        try? await Task.sleep(nanoseconds: 100_000_000)
        checkTrue("Stop closes the socket", m.wasClosed)
        check("Stop does not fall back", ev.spoken, [])
    }
    do {
        let ev = RealtimeLog()
        let c = makeCoordinator(OpenAISource(transportFactory: { ev.open(); return MockTransport(script: []) }), events: ev)
        await c.setMuted(true)
        await c.enqueue("Hello")
        _ = await within(5) { await c.waitUntilIdle() }
        check("muted sends nothing and says nothing", ev.spoken, [])
        check("muted opens no connection", ev.opened, 0)
    }
}

private final class RealtimeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _spoken: [String] = []
    private var _played = 0
    private var _opened = 0
    func spoke(_ t: String) { lock.lock(); _spoken.append(t); lock.unlock() }
    func play(_ n: Int) { lock.lock(); _played += n; lock.unlock() }
    func open() { lock.lock(); _opened += 1; lock.unlock() }
    var spoken: [String] { lock.lock(); defer { lock.unlock() }; return _spoken }
    var played: Int { lock.lock(); defer { lock.unlock() }; return _played }
    var opened: Int { lock.lock(); defer { lock.unlock() }; return _opened }
}

private struct RLocal: LocalSpeaker {
    let log: RealtimeLog
    func speak(_ text: String, onStart: @escaping @Sendable () -> Void) async { log.spoke(text); onStart() }
    func stop() {}
}

private struct RSink: AudioSink {
    let log: RealtimeLog
    func play(_ samples: [Float]) { log.play(samples.count) }
    func finishAndWait() async {}
    func stop() {}
}

private func makeCoordinator(_ source: OpenAISource, events: RealtimeLog,
                             timeouts: Timeouts = Timeouts(firstChunk: 0.3, idle: 0.3, total: 5)) -> SpeechCoordinator {
    SpeechCoordinator(local: RLocal(log: events), sink: RSink(log: events), source: source, timeouts: timeouts,
                      config: { CloudConfig(enabled: true, key: "sk-test-KEY", voice: "marin") },
                      onEvent: { _ in })
}
