import AVFoundation
import Foundation
import SayCore

/// System voice via AVSpeechSynthesizer. All synthesizer calls happen on the main queue.
final class LocalSpeakerAV: NSObject, LocalSpeaker, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let synth = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var cont: CheckedContinuation<Void, Never>?
    private var onStart: (@Sendable () -> Void)?
    /// Main-thread only. nil means the system default voice.
    var voiceID: String?
    /// Main-thread only. 1.0 is normal.
    var speed: Double = 1.0

    override init() {
        super.init()
        synth.delegate = self
    }

    func speak(_ text: String, onStart: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                let u = AVSpeechUtterance(string: text)
                if let id = self.voiceID, let v = AVSpeechSynthesisVoice(identifier: id) {
                    u.voice = v
                }
                u.rate = max(min(SpeechSpeed.localRate(self.speed), AVSpeechUtteranceMaximumSpeechRate), AVSpeechUtteranceMinimumSpeechRate)
                self.current = u
                self.cont = c
                self.onStart = onStart
                self.synth.speak(u)
            }
        }
    }

    func stop() {
        DispatchQueue.main.async {
            self.current = nil
            self.synth.stopSpeaking(at: .immediate)
            self.finish()
        }
    }

    private func finish() {
        let c = cont
        cont = nil
        onStart = nil
        c?.resume()
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        if u === current { onStart?() }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        if u === current { current = nil; finish() }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        if u === current { current = nil; finish() }
    }
}

/// Plays 24 kHz mono Float samples as they arrive.
final class PCMPlayer: AudioSink, @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private let lock = NSLock()
    private var outstanding = 0
    private var epoch = 0
    private var waiter: CheckedContinuation<Void, Never>?

    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
    }

    func play(_ samples: [Float]) {
        guard !samples.isEmpty,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buf.floatChannelData else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        for i in 0..<samples.count { ch[0][i] = samples[i] }
        lock.lock(); outstanding += 1; let e = epoch; lock.unlock()
        if !engine.isRunning { try? engine.start() }
        node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in self?.done(e) }
        if !node.isPlaying { node.play() }
    }

    private func done(_ e: Int) {
        lock.lock()
        guard e == epoch else { lock.unlock(); return }
        outstanding -= 1
        var w: CheckedContinuation<Void, Never>?
        if outstanding <= 0 { outstanding = 0; w = waiter; waiter = nil }
        lock.unlock()
        w?.resume()
    }

    func finishAndWait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if outstanding == 0 {
                lock.unlock()
                c.resume()
            } else {
                waiter = c
                lock.unlock()
            }
        }
    }

    func stop() {
        lock.lock()
        epoch += 1
        outstanding = 0
        let w = waiter
        waiter = nil
        lock.unlock()
        node.stop()
        w?.resume()
    }
}

enum SystemVoices {
    static var languageCode: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    static func installed() -> [VoiceInfo] {
        let all = AVSpeechSynthesisVoice.speechVoices().map { v -> VoiceInfo in
            let q: VoiceQuality
            switch v.quality {
            case .premium: q = .premium
            case .enhanced: q = .enhanced
            default: q = .standard
            }
            return VoiceInfo(id: v.identifier, name: v.name, language: v.language, quality: q)
        }
        return VoiceCatalog.sorted(all, languageCode: languageCode)
    }
}
