import Foundation

/// Pure chunking and de-duplication logic for preview mode.
/// Tracks how much of the field text has already been queued ("committed")
/// and only ever returns text beyond that point.
public struct PhraseChunker {
    public private(set) var committed: [Character] = []
    /// Minimum characters for a pause-stable tail to be spoken.
    public var minStableChars = 2
    /// A weak boundary (, ; :) only counts once the phrase is at least this long.
    public var weakMinChars = 12

    private static let strong: Set<Character> = [".", "!", "?"]
    private static let weak: Set<Character> = [",", ";", ":"]

    public init() {}

    public mutating func reset() { committed = [] }

    /// Mark everything currently in the field as handled (used by Stop).
    public mutating func skip(_ text: String) { committed = Array(text) }

    /// Called on every edit. Returns completed phrases not yet queued.
    /// A terminator only counts once whitespace follows it, so "3.14" and a
    /// still-being-typed "Hello." are never cut early.
    public mutating func update(_ text: String) -> [String] {
        let t = Array(text)
        reconcile(t)
        var out: [String] = []
        var cur = ""
        var consumed = committed.count
        var i = committed.count
        while i < t.count {
            let c = t[i]
            cur.append(c)
            let next: Character? = i + 1 < t.count ? t[i + 1] : nil
            var boundary = c.isNewline
            if !boundary, let n = next, n.isWhitespace {
                if Self.strong.contains(c) {
                    boundary = true
                } else if Self.weak.contains(c), Self.trim(cur).count >= weakMinChars {
                    boundary = true
                }
            }
            if boundary {
                let p = Self.trim(cur)
                if !p.isEmpty { out.append(p) }
                cur = ""
                consumed = i + 1
            }
            i += 1
        }
        committed = Array(t[0..<consumed])
        return out
    }

    /// Phrases plus the stable tail. Call after a typing pause (preview) or on Return.
    public mutating func drain(_ text: String, minChars: Int) -> [String] {
        var out = update(text)
        let t = Array(text)
        let tail = Self.trim(String(t[committed.count...]))
        if tail.count >= minChars {
            out.append(tail)
            committed = t
        }
        return out
    }

    /// Pause-stable speech (preview mode).
    public mutating func stable(_ text: String) -> [String] {
        drain(text, minChars: minStableChars)
    }

    /// Return pressed: speak whatever has not been queued, then clear state
    /// (the field is cleared after Return).
    public mutating func flush(_ text: String) -> [String] {
        let out = drain(text, minChars: 1)
        reset()
        return out
    }

    /// Keep `committed` a prefix of the new text.
    /// - empty text or fully replaced text (no common prefix): start fresh
    /// - edit inside already-queued text: stays silent, never re-spoken
    private mutating func reconcile(_ t: [Character]) {
        if t.isEmpty { committed = []; return }
        var d = 0
        let m = min(t.count, committed.count)
        while d < m && t[d] == committed[d] { d += 1 }
        if d == committed.count { return }
        if d == 0 { committed = []; return }
        committed = Array(t.prefix(m))
    }

    private static func trim(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
