import Foundation

public enum CloudError: Error, Equatable {
    case unauthorized, paymentRequired, textTooLong, rateLimited
    case http(Int), timeout, network, badResponse, emptyAudio

    /// Safe to show in UI: never contains the key or the spoken text.
    public var message: String {
        switch self {
        case .unauthorized: return "key rejected"
        case .paymentRequired: return "account out of credit"
        case .textTooLong: return "text too long"
        case .rateLimited: return "rate limited"
        case .http(let c): return "HTTP \(c)"
        case .timeout: return "timed out"
        case .network: return "network error"
        case .badResponse: return "bad response"
        case .emptyAudio: return "no audio returned"
        }
    }
}

public protocol StreamingSource: Sendable {
    /// Raw 24 kHz mono signed 16-bit little-endian PCM, as it arrives.
    func stream(text: String, key: String, voice: String) -> AsyncThrowingStream<Data, Error>
}

/// Cloud settings snapshot. The key is redacted when printed.
public struct CloudConfig: CustomStringConvertible, Sendable {
    public var enabled: Bool
    public var key: String?
    public var voice: String

    public init(enabled: Bool = false, key: String? = nil, voice: String = XAISource.defaultVoice) {
        self.enabled = enabled
        self.key = key
        self.voice = voice
    }

    public var description: String {
        "CloudConfig(enabled: \(enabled), key: \(key == nil ? "none" : "<redacted>"), voice: \(voice))"
    }
}

/// Non-secret preferences. Cloud is off unless the user turns it on.
public struct SayDefaults {
    private let d: UserDefaults
    public init(_ d: UserDefaults = .standard) { self.d = d }

    public var cloudEnabled: Bool {
        get { d.bool(forKey: "say.cloudEnabled") }
        nonmutating set { d.set(newValue, forKey: "say.cloudEnabled") }
    }
    public var cloudVoice: String {
        get { d.string(forKey: "say.xaiVoice") ?? XAISource.defaultVoice }
        nonmutating set { d.set(newValue, forKey: "say.xaiVoice") }
    }
    public var localVoiceID: String? {
        get { d.string(forKey: "say.localVoice") }
        nonmutating set { d.set(newValue, forKey: "say.localVoice") }
    }
}

/// Removes control, zero-width and bidi-override characters and collapses whitespace, so
/// pasted text cannot smuggle invisible content into a provider request. No escape
/// sequences or regexes on purpose: plain codepoint comparisons only.
public enum TextSanitizer {
    static func isSpace(_ c: UInt32) -> Bool { c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d || c == 0xa0 }

    static func isStripped(_ c: UInt32) -> Bool {
        if c < 0x20 { return !isSpace(c) }
        if c == 0x7f { return true }
        if c >= 0x80 && c < 0xa0 { return true }
        if c >= 0x200b && c <= 0x200f { return true }
        if c >= 0x202a && c <= 0x202e { return true }
        if c >= 0x2060 && c <= 0x2064 { return true }
        if c >= 0x2066 && c <= 0x2069 { return true }
        if c == 0xfeff { return true }
        return false
    }

    public static func clean(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var pendingSpace = false
        for u in text.unicodeScalars {
            let v = u.value
            if isStripped(v) { continue }
            if isSpace(v) {
                pendingSpace = !out.isEmpty
                continue
            }
            if pendingSpace { out.append(Unicode.Scalar(0x20)!); pendingSpace = false }
            out.append(u)
        }
        return String(out)
    }
}

/// xAI text-to-speech, REST: POST https://api.grok.com/v1/tts
/// Authorization: Bearer <key>. Body: text, voice_id, language, output_format {codec, sample_rate}.
/// Docs: https://docs.grok.com/developers/model-capabilities/audio/text-to-speech
/// (docs.x.ai redirects there). The docs do not promise chunked HTTP streaming for this
/// endpoint, so first-audio latency must be measured; audio is played as bytes arrive.
public struct XAISource: StreamingSource {
    public static let defaultVoice = "eve"
    /// Single base URL constant so it is a one-line change if the docs host differs.
    public static let endpoint = "https://api.grok.com/v1/tts"
    /// The API allows 60,000 characters; cap far lower to bound cost and latency.
    public static let safeChars = 5000
    public static let voices: [(id: String, label: String)] = [
        ("eve", "Eve"), ("ara", "Ara"), ("leo", "Leo"),
        ("rex", "Rex"), ("sal", "Sal"), ("luna", "Luna"),
    ]

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let s = session {
            self.session = s
        } else {
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 8
            c.timeoutIntervalForResource = 30
            c.waitsForConnectivity = false
            c.urlCache = nil
            c.httpCookieStorage = nil
            self.session = URLSession(configuration: c)
        }
    }

    private struct OutputFormat: Encodable {
        let codec = "pcm"
        let sample_rate = 24000
    }

    private struct Body: Encodable {
        let text: String
        let voice_id: String
        let language = "auto"
        let output_format = OutputFormat()
    }

    public static func makeRequest(text: String, key: String, voice: String) -> URLRequest {
        var req = URLRequest(url: URL(string: endpoint)!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(Body(text: text, voice_id: voice))
        req.timeoutInterval = 8
        return req
    }

    public static func mapStatus(_ code: Int) -> CloudError? {
        switch code {
        case 200..<300: return nil
        case 401, 403: return .unauthorized
        case 402: return .paymentRequired
        case 413: return .textTooLong
        case 429: return .rateLimited
        default: return .http(code)
        }
    }

    public func stream(text: String, key: String, voice: String) -> AsyncThrowingStream<Data, Error> {
        let session = self.session
        return AsyncThrowingStream { cont in
            let task = Task {
                do {
                    let (bytes, resp) = try await session.bytes(for: Self.makeRequest(text: text, key: key, voice: voice))
                    guard let http = resp as? HTTPURLResponse else { throw CloudError.badResponse }
                    if let e = Self.mapStatus(http.statusCode) { throw e }
                    var buf = Data()
                    for try await b in bytes {
                        buf.append(b)
                        if buf.count >= 2048 {
                            cont.yield(buf)
                            buf.removeAll(keepingCapacity: true)
                        }
                    }
                    if !buf.isEmpty { cont.yield(buf) }
                    cont.finish()
                } catch let e as CloudError {
                    cont.finish(throwing: e)
                } catch is CancellationError {
                    cont.finish()
                } catch let e as URLError {
                    cont.finish(throwing: e.code == .timedOut ? CloudError.timeout : CloudError.network)
                } catch {
                    cont.finish(throwing: CloudError.network)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}
