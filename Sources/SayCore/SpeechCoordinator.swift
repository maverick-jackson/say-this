import Foundation

public protocol LocalSpeaker: Sendable {
    /// Returns when speech finished or was stopped.
    func speak(_ text: String, onStart: @escaping @Sendable () -> Void) async
    func stop()
}

public protocol AudioSink: Sendable {
    func play(_ samples: [Float])
    /// Returns when everything scheduled has played, or after stop().
    func finishAndWait() async
    func stop()
}

public enum SpeechEvent: Equatable {
    case audioStarted
    case idle
    /// Cloud failed before any audio played; the phrase was spoken by the system voice.
    case cloudFellBack(String)
    /// Cloud failed after audio already played; the phrase is NOT repeated.
    case cloudCutOff(String)
}

public enum Route { case auto, localOnly }

public struct Timeouts: Sendable {
    public var firstChunk: Double
    public var idle: Double
    public var total: Double

    public init(firstChunk: Double, idle: Double, total: Double) {
        self.firstChunk = firstChunk
        self.idle = idle
        self.total = total
    }

    public static let standard = Timeouts(firstChunk: 10, idle: 5, total: 30)
}

private final class StreamProgress: @unchecked Sendable {
    private let lock = NSLock()
    private let limits: Timeouts
    private let start = Date()
    private var last = Date()
    private var chunks = 0
    private(set) var played = false
    private(set) var timedOut = false

    init(_ limits: Timeouts) { self.limits = limits }

    func touch() { lock.lock(); last = Date(); chunks += 1; lock.unlock() }

    /// True the first time audio is produced.
    func markAudio() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let first = !played
        played = true
        return first
    }

    func expired() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        let limit = chunks == 0 ? limits.firstChunk : limits.idle
        let since = chunks == 0 ? start : last
        if now.timeIntervalSince(since) > limit || now.timeIntervalSince(start) > limits.total {
            timedOut = true
            return true
        }
        return false
    }

    var didTimeOut: Bool { lock.lock(); defer { lock.unlock() }; return timedOut }
    var didPlay: Bool { lock.lock(); defer { lock.unlock() }; return played }
}

/// Serial speech queue: cloud (if opted in) with system-voice fallback, safe Stop and Mute.
public actor SpeechCoordinator {
    private let local: LocalSpeaker
    private let sink: AudioSink
    private let source: StreamingSource
    private let config: @Sendable () -> CloudConfig
    private let onEvent: @Sendable (SpeechEvent) -> Void
    private let timeouts: Timeouts

    private var queue: [(String, Route)] = []
    private var worker: Task<Void, Never>?
    private var generation = 0
    private var muted = false

    public init(local: LocalSpeaker, sink: AudioSink, source: StreamingSource,
                timeouts: Timeouts = .standard,
                config: @escaping @Sendable () -> CloudConfig,
                onEvent: @escaping @Sendable (SpeechEvent) -> Void) {
        self.local = local
        self.sink = sink
        self.source = source
        self.timeouts = timeouts
        self.config = config
        self.onEvent = onEvent
    }

    public func setMuted(_ value: Bool) {
        muted = value
        if value { stopAll() }
    }

    public func stop() { stopAll() }

    public func enqueue(_ text: String, route: Route = .auto) {
        guard !muted else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        queue.append((t, route))
        if worker == nil {
            let gen = generation
            worker = Task { await self.runWorker(gen) }
        }
    }

    public func waitUntilIdle() async {
        while let w = worker { await w.value }
    }

    private func stopAll() {
        generation += 1
        queue.removeAll()
        worker?.cancel()
        worker = nil
        local.stop()
        sink.stop()
        onEvent(.idle)
    }

    private func runWorker(_ gen: Int) async {
        while gen == generation, !queue.isEmpty {
            let (text, route) = queue.removeFirst()
            await process(text, route, gen)
        }
        if gen == generation {
            worker = nil
            onEvent(.idle)
        }
    }

    private enum Outcome {
        case done, stopped
        case failedBeforeAudio(String)
        case failedAfterAudio(String)
    }

    private func process(_ text: String, _ route: Route, _ gen: Int) async {
        let cfg = config()
        let clean = TextSanitizer.clean(text)
        if route == .auto, cfg.enabled, let key = cfg.key, !key.isEmpty,
           !clean.isEmpty, clean.count <= OpenAISource.safeChars {
            Probe.shared.reset()
            Probe.shared.mark("phrase_start")
            switch await runCloud(clean, key, cfg.voice, cfg.speed, gen) {
            case .done, .stopped:
                return
            case .failedAfterAudio(let why):
                onEvent(.cloudCutOff(why))
                return
            case .failedBeforeAudio(let why):
                if gen != generation { return }
                onEvent(.cloudFellBack(why))
            }
        }
        guard gen == generation, !muted else { return }
        let ev = onEvent
        await local.speak(text, onStart: { ev(.audioStarted) })
    }

    private func runCloud(_ text: String, _ key: String, _ voice: String, _ speed: Double, _ gen: Int) async -> Outcome {
        let progress = StreamProgress(timeouts)
        let source = self.source
        let sink = self.sink
        let ev = self.onEvent

        let consume = Task { () -> CloudError? in
            var dec = PCM16Decoder()
            do {
                for try await chunk in source.stream(text: text, key: key, voice: voice, speed: speed) {
                    progress.touch()
                    let samples = dec.decode(chunk)
                    if !samples.isEmpty {
                        if progress.markAudio() { Probe.shared.mark("first_audio_scheduled"); ev(.audioStarted) }
                        sink.play(samples)
                    }
                }
                return nil
            } catch let e as CloudError {
                return e
            } catch {
                return .network
            }
        }
        let watchdog = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000)
                if progress.expired() { consume.cancel(); return }
            }
        }
        var failure: CloudError? = await withTaskCancellationHandler {
            await consume.value
        } onCancel: {
            consume.cancel()
        }
        watchdog.cancel()

        if gen != generation { return .stopped }
        if progress.didTimeOut { failure = .timeout }
        if failure == nil, !progress.didPlay { failure = .emptyAudio }
        if let f = failure {
            if progress.didPlay {
                await sink.finishAndWait()
                return .failedAfterAudio(f.message)
            }
            return .failedBeforeAudio(f.message)
        }
        await sink.finishAndWait()
        return gen == generation ? .done : .stopped
    }
}
