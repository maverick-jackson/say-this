import Foundation

/// Decodes a stream of little-endian signed 16-bit PCM bytes into Float samples.
/// Chunk boundaries may fall mid-sample; a dangling byte is carried to the next call.
public struct PCM16Decoder {
    private var carry: UInt8?

    public init() {}

    public mutating func decode(_ data: Data) -> [Float] {
        var bytes: [UInt8] = []
        if let c = carry { bytes.append(c); carry = nil }
        bytes.append(contentsOf: data)
        if bytes.count % 2 == 1 { carry = bytes.removeLast() }
        var out: [Float] = []
        out.reserveCapacity(bytes.count / 2)
        var i = 0
        while i + 1 < bytes.count {
            let raw = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
            out.append(Float(Int16(bitPattern: raw)) / 32768.0)
            i += 2
        }
        return out
    }
}
