import Foundation
import SayCore

// MARK: fakes

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [SpeechEvent] = []
    private var _spoken: [String] = []
    private var _played = 0
    private var _stops = 0
    private var _calls: [String] = []

    func event(_ e: SpeechEvent) { lock.lock(); _events.append(e); lock.unlock() }
    func spoke(_ t: String) { lock.lock(); _spoken.append(t); lock.unlock() }
    func play(_ n: Int) { lock.lock(); _played += n; lock.unlock() }
    func stop() { lock.lock(); _stops += 1; lock.unlock() }
    func call(_ t: String) { lock.lock(); _calls.append(t); lock.unlock() }

    var events: [SpeechEvent] { lock.lock(); defer { lock.unlock() }; return _events }
    var spoken: [String] { lock.lock(); defer { lock.unlock() }; return _spoken }
    var played: Int { lock.lock(); defer { lock.unlock() }; return _played }
    var stops: Int { lock.lock(); defer { lock.unlock() }; return _stops }
    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }
    func count(_ e: SpeechEvent) -> Int { events.filter { $0 == e }.count }
}

private struct FakeLocal: LocalSpeaker {
    let log: Log
    func speak(_ text: String, onStart: @escaping @Sendable () -> Void) async {
        log.spoke(text)
        onStart()
    }
    func stop() {}
}

private struct FakeSink: AudioSink {
    let log: Log
    func play(_ samples: [Float]) { log.play(samples.count) }
    func finishAndWait() async {}
    func stop() { log.stop() }
}

private enum Script: Sendable {
    case chunks([Int])                    // byte counts, then finish
    case failBeforeAudio(CloudError)
    case chunksThenFail([Int], CloudError)
    case hang
    case slow(count: Int, bytes: Int, gapMs: Int)
}

private struct FakeSource: StreamingSource {
    let log: Log
    let script: Script

    func stream(text: String, key: String, voice: String, speed: Double) -> AsyncThrowingStream<Data, Error> {
        log.call(text)
        let script = self.script
        return AsyncThrowingStream { cont in
            let t = Task {
                switch script {
                case .chunks(let sizes):
                    for n in sizes { cont.yield(Data(count: n)) }
                    cont.finish()
                case .failBeforeAudio(let e):
                    cont.finish(throwing: e)
                case .chunksThenFail(let sizes, let e):
                    for n in sizes { cont.yield(Data(count: n)) }
                    cont.finish(throwing: e)
                case .hang:
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    cont.finish()
                case .slow(let count, let bytes, let gap):
                    for _ in 0..<count {
                        if Task.isCancelled { break }
                        cont.yield(Data(count: bytes))
                        try? await Task.sleep(nanoseconds: UInt64(gap) * 1_000_000)
                    }
                    cont.finish()
                }
            }
            cont.onTermination = { _ in t.cancel() }
        }
    }
}

private func make(_ script: Script, enabled: Bool = true, key: String? = "k",
                  timeouts: Timeouts = Timeouts(firstChunk: 0.3, idle: 0.3, total: 5)) -> (SpeechCoordinator, Log) {
    let log = Log()
    let c = SpeechCoordinator(
        local: FakeLocal(log: log), sink: FakeSink(log: log), source: FakeSource(log: log, script: script),
        timeouts: timeouts,
        config: { CloudConfig(enabled: enabled, key: key) },
        onEvent: { log.event($0) })
    return (c, log)
}

// MARK: checks

func asyncChecks() async {
    // Streaming success, odd chunk boundary: 5 + 7 bytes = 12 bytes = 6 samples
    do {
        let (c, log) = make(.chunks([5, 7]))
        await c.enqueue("Hello")
        let ok = await within(5) { await c.waitUntilIdle() }
        checkTrue("stream completes in bound", ok)
        check("stream plays all samples", log.played, 6)
        check("no system voice when cloud works", log.spoken, [])
        check("one audioStarted", log.count(.audioStarted), 1)
        check("source got only the phrase", log.calls, ["Hello"])
    }
    // Privacy defaults: off, no key, too long, localOnly route => never any network call
    do {
        let (c, log) = make(.chunks([4]), enabled: false)
        await c.enqueue("Hi there")
        _ = await within(5) { await c.waitUntilIdle() }
        check("cloud off: zero calls", log.calls, [])
        check("cloud off: system voice spoke", log.spoken, ["Hi there"])
    }
    do {
        let (c, log) = make(.chunks([4]), enabled: true, key: nil)
        await c.enqueue("Hi")
        _ = await within(5) { await c.waitUntilIdle() }
        check("no key: zero calls", log.calls, [])
        check("no key: system voice", log.spoken, ["Hi"])
    }
    do {
        let (c, log) = make(.chunks([4]), enabled: true, key: "")
        await c.enqueue("Hi")
        _ = await within(5) { await c.waitUntilIdle() }
        check("empty key: zero calls", log.calls, [])
    }
    do {
        let (c, log) = make(.chunks([4]))
        let long = String(repeating: "a", count: OpenAISource.safeChars + 1)
        await c.enqueue(long)
        _ = await within(5) { await c.waitUntilIdle() }
        check("over limit: zero calls", log.calls, [])
        check("over limit: system voice", log.spoken.count, 1)
    }
    do {
        let (c, log) = make(.chunks([4]))
        await c.enqueue("Sample", route: .localOnly)
        _ = await within(5) { await c.waitUntilIdle() }
        check("localOnly route: zero calls", log.calls, [])
        check("localOnly route: system voice", log.spoken, ["Sample"])
    }
    // Sanitization before anything leaves the machine
    do {
        let zw = String(Unicode.Scalar(0x200b)!)
        let (c, log) = make(.chunks([4]))
        await c.enqueue("  He" + zw + "llo   there ")
        _ = await within(5) { await c.waitUntilIdle() }
        check("cloud receives sanitized text", log.calls, ["Hello there"])
        let (c2, log2) = make(.chunks([4]))
        await c2.enqueue(zw + zw, route: .auto)
        _ = await within(5) { await c2.waitUntilIdle() }
        check("invisible-only text sends nothing", log2.calls, [])
    }
    // Failure before audio => fallback, spoken once
    do {
        let (c, log) = make(.failBeforeAudio(.unauthorized))
        await c.enqueue("Hello")
        let ok = await within(5) { await c.waitUntilIdle() }
        checkTrue("fail-before-audio in bound", ok)
        check("fallback speaks once", log.spoken, ["Hello"])
        check("fallback event", log.count(.cloudFellBack("key rejected")), 1)
    }
    // Failure after partial audio => no replay
    do {
        let (c, log) = make(.chunksThenFail([4, 4], .network))
        await c.enqueue("Hello")
        _ = await within(5) { await c.waitUntilIdle() }
        check("partial audio played", log.played, 4)
        check("no replay after partial", log.spoken, [])
        check("cut-off event", log.count(.cloudCutOff("network error")), 1)
        check("no fallback event after partial", log.events.contains(.cloudFellBack("network error")), false)
    }
    // Empty audio => fallback
    do {
        let (c, log) = make(.chunks([]))
        await c.enqueue("Hello")
        _ = await within(5) { await c.waitUntilIdle() }
        check("empty stream falls back", log.spoken, ["Hello"])
    }
    // Hang => first-chunk timeout => fallback
    do {
        let (c, log) = make(.hang)
        await c.enqueue("Hello")
        let ok = await within(5) { await c.waitUntilIdle() }
        checkTrue("hang times out in bound", ok)
        check("timeout falls back", log.spoken, ["Hello"])
        check("timeout event", log.count(.cloudFellBack("timed out")), 1)
    }
    // Stop cancels mid-stream, drops later chunks, no fallback, queue usable after
    do {
        let (c, log) = make(.slow(count: 50, bytes: 4, gapMs: 40), timeouts: Timeouts(firstChunk: 1, idle: 1, total: 10))
        await c.enqueue("Long phrase")
        try? await Task.sleep(nanoseconds: 150_000_000)
        await c.stop()
        try? await Task.sleep(nanoseconds: 60_000_000)
        let playedAtStop = log.played
        try? await Task.sleep(nanoseconds: 250_000_000)
        checkTrue("audio started before stop", playedAtStop > 0)
        check("no audio after stop", log.played, playedAtStop)
        checkTrue("sink stopped", log.stops >= 1)
        check("stop does not fall back to speech", log.spoken, [])
        await c.enqueue("Again", route: .localOnly)
        _ = await within(5) { await c.waitUntilIdle() }
        check("queue works after stop", log.spoken, ["Again"])
    }
    // Stop drops queued phrases
    do {
        let (c, log) = make(.slow(count: 50, bytes: 4, gapMs: 40), timeouts: Timeouts(firstChunk: 1, idle: 1, total: 10))
        await c.enqueue("one")
        await c.enqueue("two")
        await c.enqueue("three")
        try? await Task.sleep(nanoseconds: 100_000_000)
        await c.stop()
        try? await Task.sleep(nanoseconds: 250_000_000)
        check("only first phrase reached the network", log.calls, ["one"])
    }
    // Mute drops everything, and mid-stream mute stops audio
    do {
        let (c, log) = make(.chunks([4]))
        await c.setMuted(true)
        await c.enqueue("Hello")
        _ = await within(5) { await c.waitUntilIdle() }
        check("muted: no calls", log.calls, [])
        check("muted: no speech", log.spoken, [])
        check("muted: no audio", log.played, 0)
        await c.setMuted(false)
        await c.enqueue("Hello")
        _ = await within(5) { await c.waitUntilIdle() }
        check("unmuted speaks", log.played, 2)
    }
    do {
        let (c, log) = make(.slow(count: 50, bytes: 4, gapMs: 40), timeouts: Timeouts(firstChunk: 1, idle: 1, total: 10))
        await c.enqueue("Hello")
        try? await Task.sleep(nanoseconds: 120_000_000)
        await c.setMuted(true)
        try? await Task.sleep(nanoseconds: 60_000_000)
        let at = log.played
        try? await Task.sleep(nanoseconds: 250_000_000)
        check("mute mid-stream halts audio", log.played, at)
        check("mute mid-stream does not replay", log.spoken, [])
    }
    // Ordering: phrases run one at a time, in order
    do {
        let (c, log) = make(.chunks([4]))
        await c.enqueue("a")
        await c.enqueue("b")
        await c.enqueue("c")
        _ = await within(5) { await c.waitUntilIdle() }
        check("phrases in order", log.calls, ["a", "b", "c"])
    }
}
