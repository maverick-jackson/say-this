import Foundation

/// Speaking speed shared by the built-in and cloud voices. 1.0 is normal.
public enum SpeechSpeed {
    public static let minimum = 0.8
    public static let maximum = 1.25
    public static let standard = 1.0
    public static let step = 0.05

    public static func clamp(_ v: Double) -> Double {
        if v.isNaN { return standard }
        let c = min(max(v, minimum), maximum)
        return (c * 100).rounded() / 100
    }

    /// AVSpeechUtterance.rate (0 to 1, 0.5 is the default). Apple's scale is not documented as
    /// linear, so this mapping is an approximation that must be measured on the Mac.
    public static func localRate(_ speed: Double) -> Float {
        Float(0.5 + (clamp(speed) - 1.0) * 0.25)
    }

    public static func label(_ speed: Double) -> String {
        String(format: "%.2fx", clamp(speed))
    }
}
