import Foundation

/// Local timing marks for one phrase, to see where time to first audio goes.
/// Records only mark names and milliseconds, never text or keys. Prints to stderr
/// only when the environment variable SAYTHIS_PROBE=1 is set. No network, no files.
public final class Probe: @unchecked Sendable {
    public static let shared = Probe()

    private let lock = NSLock()
    private var start = Date()
    private var marks: [(name: String, ms: Double)] = []
    private let printing = ProcessInfo.processInfo.environment["SAYTHIS_PROBE"] == "1"

    public init() {}

    public func reset() {
        lock.lock()
        start = Date()
        marks.removeAll()
        lock.unlock()
        if printing { FileHandle.standardError.write(Data("probe ---- new phrase\n".utf8)) }
    }

    public func mark(_ name: String) {
        lock.lock()
        let ms = Date().timeIntervalSince(start) * 1000
        marks.append((name, ms))
        lock.unlock()
        if printing { FileHandle.standardError.write(Data("probe \(name) +\(Int(ms))ms\n".utf8)) }
    }

    public var snapshot: [(name: String, ms: Double)] {
        lock.lock(); defer { lock.unlock() }
        return marks
    }
}
