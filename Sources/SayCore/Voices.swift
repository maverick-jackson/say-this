import Foundation

public enum VoiceQuality: Int, Comparable {
    case standard = 0, enhanced = 1, premium = 2

    public static func < (a: VoiceQuality, b: VoiceQuality) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .standard: return "Default"
        case .enhanced: return "Enhanced"
        case .premium: return "Premium"
        }
    }
}

public struct VoiceInfo: Equatable {
    public let id: String
    public let name: String
    public let language: String
    public let quality: VoiceQuality

    public init(id: String, name: String, language: String, quality: VoiceQuality) {
        self.id = id
        self.name = name
        self.language = language
        self.quality = quality
    }

    public var label: String { "\(name) (\(language)) - \(quality.label)" }
}

public enum VoiceCatalog {
    static func matches(_ language: String, _ code: String) -> Bool {
        let l = language.lowercased().replacingOccurrences(of: "_", with: "-")
        let c = code.lowercased()
        return l == c || l.hasPrefix(c + "-")
    }

    /// Voices for the system language first, then best quality, then name.
    public static func sorted(_ voices: [VoiceInfo], languageCode: String) -> [VoiceInfo] {
        voices.sorted { a, b in
            let am = matches(a.language, languageCode), bm = matches(b.language, languageCode)
            if am != bm { return am }
            if a.quality != b.quality { return a.quality > b.quality }
            if a.name != b.name { return a.name < b.name }
            return a.id < b.id
        }
    }

    /// Best installed Enhanced/Premium voice for the language, or nil to keep the system default.
    public static func bestDefault(_ voices: [VoiceInfo], languageCode: String) -> VoiceInfo? {
        guard let top = sorted(voices, languageCode: languageCode).first,
              matches(top.language, languageCode), top.quality > .standard else { return nil }
        return top
    }
}
