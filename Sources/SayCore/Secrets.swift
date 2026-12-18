import Foundation

public enum SecretStoreError: Error, Equatable {
    case emptyKey
    case accessDenied
    case interactionNotAllowed
    case unexpected(Int32)

    /// Safe to show in UI: never contains key material.
    public var message: String {
        switch self {
        case .emptyKey: return "Enter a key first."
        case .accessDenied: return "Keychain access was denied. Allow access and try again."
        case .interactionNotAllowed: return "Keychain is locked. Unlock your Mac and try again."
        case .unexpected(let s): return "Keychain error \(s)."
        }
    }
}

/// What an attributes-only lookup found. Distinct so a locked or interaction-gated item is
/// not mistaken for a missing one or for a failure.
public enum KeyPresence: Equatable {
    case absent
    case present
    case presentNeedsInteraction
}

public protocol SecretStore: Sendable {
    /// Existence only (attributes, no key data), with interactive authentication disallowed.
    func presence() throws -> KeyPresence
    func exists() throws -> Bool
    func get() throws -> String?
    func set(_ value: String) throws
    func delete() throws
}

/// One Keychain item (service and account fixed by the implementation).
/// Returns raw OSStatus values so the logic below is testable without a real Keychain.
public protocol KeychainBackend: Sendable {
    func add(_ data: Data) -> Int32
    func update(_ data: Data) -> Int32
    func read() -> (Int32, Data?)
    /// Attributes-only lookup, never returns the key data.
    func exists() -> Int32
    func remove() -> Int32
}

public enum KeychainStatus {
    public static let success: Int32 = 0
    public static let userCanceled: Int32 = -128
    public static let authFailed: Int32 = -25293
    public static let duplicate: Int32 = -25299
    public static let notFound: Int32 = -25300
    public static let interactionNotAllowed: Int32 = -25308

    public static func map(_ s: Int32) -> SecretStoreError {
        switch s {
        case authFailed, userCanceled: return .accessDenied
        case interactionNotAllowed: return .interactionNotAllowed
        default: return .unexpected(s)
        }
    }
}

public struct KeychainSecretStore: SecretStore {
    private let backend: KeychainBackend

    public init(backend: KeychainBackend) { self.backend = backend }

    public func presence() throws -> KeyPresence {
        let status = backend.exists()
        if status == KeychainStatus.success { return .present }
        if status == KeychainStatus.notFound { return .absent }
        // Interaction was disallowed and the item would need it (or the keychain is locked).
        if status == KeychainStatus.interactionNotAllowed { return .presentNeedsInteraction }
        throw KeychainStatus.map(status)
    }

    public func exists() throws -> Bool { try presence() != .absent }

    public func get() throws -> String? {
        let (status, data) = backend.read()
        if status == KeychainStatus.notFound { return nil }
        guard status == KeychainStatus.success else { throw KeychainStatus.map(status) }
        guard let data = data, let s = String(data: data, encoding: .utf8) else {
            throw SecretStoreError.unexpected(-1)
        }
        return s
    }

    public func set(_ value: String) throws {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { throw SecretStoreError.emptyKey }
        let data = Data(v.utf8)
        var status = backend.update(data)
        if status == KeychainStatus.notFound { status = backend.add(data) }
        guard status == KeychainStatus.success else { throw KeychainStatus.map(status) }
    }

    public func delete() throws {
        let status = backend.remove()
        guard status == KeychainStatus.success || status == KeychainStatus.notFound else {
            throw KeychainStatus.map(status)
        }
    }
}

#if canImport(Security)
import Security
import LocalAuthentication

/// Generic-password item in the user's login Keychain, this-device-only.
public struct SecItemBackend: KeychainBackend {
    private let service: String
    private let account: String

    public init(service: String = "SayThis", account: String = "openai-api-key") {
        self.service = service
        self.account = account
    }

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func add(_ data: Data) -> Int32 {
        var q = base
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil)
    }

    public func update(_ data: Data) -> Int32 {
        SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    }

    public func read() -> (Int32, Data?) {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        return (s, out as? Data)
    }

    public func exists() -> Int32 {
        var q = base
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        // Attributes only (no key data), and interactive authentication is explicitly disallowed
        // through an LAContext, so this lookup is meant never to show a prompt. Not yet confirmed
        // on a Mac: see docs/MAC_TEST.md section 6.
        let ctx = LAContext()
        ctx.interactionNotAllowed = true
        q[kSecUseAuthenticationContext as String] = ctx
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out)
    }

    public func remove() -> Int32 { SecItemDelete(base as CFDictionary) }
}
#endif
