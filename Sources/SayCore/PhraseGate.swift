import Foundation

/// Keeps phrases in order while a cloud phrase may be waiting for the Keychain key.
/// Phrases that do not need the key are released as soon as nothing is ahead of them.
/// Pure value type so ordering, Stop, and switching cloud off can be tested.
public struct PhraseGate {
    public struct Released: Equatable {
        public let phrase: String
        public let route: Route

        public init(phrase: String, route: Route) {
            self.phrase = phrase
            self.route = route
        }
    }

    private struct Item {
        let id: Int
        var phrase: String
        var route: Route
        var ready: Bool
    }

    private var items: [Item] = []
    private var nextID = 0

    public init() {}

    public var waitingCount: Int { items.filter { !$0.ready }.count }

    public mutating func add(_ phrase: String, route: Route, needsKey: Bool) -> (id: Int, released: [Released]) {
        let id = nextID
        nextID += 1
        items.append(Item(id: id, phrase: phrase, route: route, ready: !needsKey))
        return (id, releaseReady())
    }

    /// The key finished loading (or failed) for this phrase. Unknown ids (dropped by Stop or Mute,
    /// or already switched to the built-in voice) release nothing, so no stale cloud speech.
    public mutating func markReady(_ id: Int) -> [Released] {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return [] }
        items[i].ready = true
        return releaseReady()
    }

    /// Cloud was turned off or the user chose the built-in voice: stop waiting for the key,
    /// speak the waiting phrases with the built-in voice, keep their order.
    public mutating func switchWaitingToLocal() -> [Released] {
        for i in items.indices {
            items[i].route = .localOnly
            items[i].ready = true
        }
        return releaseReady()
    }

    /// Stop or Mute: drop everything still waiting.
    public mutating func clear() { items.removeAll() }

    private mutating func releaseReady() -> [Released] {
        var out: [Released] = []
        while let first = items.first, first.ready {
            items.removeFirst()
            out.append(Released(phrase: first.phrase, route: first.route))
        }
        return out
    }
}
