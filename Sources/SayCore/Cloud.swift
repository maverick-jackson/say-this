import Foundation

public enum CloudError: Error, Equatable {
    case unauthorized, paymentRequired, textTooLong, rateLimited
    case http(Int), timeout, network, badResponse, emptyAudio

    public static func fromStatus(_ code: Int) -> CloudError? {
        switch code {
        case 200..<300: return nil
        case 401, 403: return .unauthorized
        case 402: return .paymentRequired
        case 413: return .textTooLong
        case 429: return .rateLimited
        default: return .http(code)
        }
    }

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
    func stream(text: String, key: String, voice: String, speed: Double) -> AsyncThrowingStream<Data, Error>
}

/// Cloud settings snapshot. The key is redacted when printed.
public struct CloudConfig: CustomStringConvertible, Sendable {
    public var enabled: Bool
    public var key: String?
    public var voice: String
    public var speed: Double

    public init(enabled: Bool = false, key: String? = nil, voice: String = OpenAISource.defaultVoice,
                speed: Double = SpeechSpeed.standard) {
        self.enabled = enabled
        self.key = key
        self.voice = voice
        self.speed = speed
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
        get { d.bool(forKey: "say.openaiCloudEnabled") }
        nonmutating set { d.set(newValue, forKey: "say.openaiCloudEnabled") }
    }
    public var cloudVoice: String {
        get { d.string(forKey: "say.openaiVoice") ?? OpenAISource.defaultVoice }
        nonmutating set { d.set(newValue, forKey: "say.openaiVoice") }
    }
    public var speed: Double {
        get { SpeechSpeed.clamp((d.object(forKey: "say.speed") as? Double) ?? SpeechSpeed.standard) }
        nonmutating set { d.set(SpeechSpeed.clamp(newValue), forKey: "say.speed") }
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
