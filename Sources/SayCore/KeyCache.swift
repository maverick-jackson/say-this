import Foundation

/// Holds the cloud key in memory so the Keychain is read at most once per session, and only
/// when cloud voice is actually used. Offline use and ordinary UI never read key data.
/// Existence checks use attributes only, which do not need access to the key itself.
public final class KeyCache: @unchecked Sendable {
    public enum State: Equatable {
        case unknown
        case loaded
        case missing
        case denied(SecretStoreError)
    }

    private let store: SecretStore
    private let lock = NSLock()
    private let loadLock = NSLock()
    private var key: String?
    private var state: State = .unknown
    /// Bumped by didSave, didDelete and retry. A read started under an older generation is stale.
    private var generation = 0

    public init(store: SecretStore) { self.store = store }

    /// In-memory key, never touches the Keychain.
    public var cachedKey: String? {
        lock.lock(); defer { lock.unlock() }
        return key
    }

    public var currentState: State {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    /// Does an item exist? Never reads the key data and should not prompt.
    public func hasKey() throws -> Bool { try store.presence() != .absent }

    /// Reads the key from the Keychain at most once until retry() or a save/delete.
    /// A denial or a missing item is remembered, so repeated phrases do not re-prompt.
    /// May block while macOS shows its prompt: call off the main thread.
    @discardableResult
    public func loadIfNeeded() -> State {
        loadLock.lock(); defer { loadLock.unlock() }
        lock.lock()
        if state != .unknown { let s = state; lock.unlock(); return s }
        let lease = generation
        lock.unlock()

        var newKey: String?
        var newState: State
        do {
            if let k = try store.get() { newKey = k; newState = .loaded } else { newState = .missing }
        } catch let e as SecretStoreError {
            newState = .denied(e)
        } catch {
            newState = .denied(.unexpected(-1))
        }
        // The read may have waited on a system prompt. Only publish it if nothing changed meanwhile;
        // a save, delete or retry that happened during the wait wins and the stale result is dropped.
        lock.lock()
        defer { lock.unlock() }
        if lease == generation && state == .unknown {
            key = newKey
            state = newState
        }
        return state
    }

    /// The user just saved a key: remember it, no read needed.
    public func didSave(_ value: String) {
        lock.lock()
        key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        state = .loaded
        generation += 1
        lock.unlock()
    }

    public func didDelete() {
        lock.lock()
        key = nil
        state = .missing
        generation += 1
        lock.unlock()
    }

    /// Allow exactly one more read (after the user fixed access or asked to retry).
    public func retry() {
        lock.lock()
        key = nil
        state = .unknown
        generation += 1
        lock.unlock()
    }
}
