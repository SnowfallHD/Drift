import Foundation
import Security

/// A QR payload, never a URL that can be registered or opened by another app.
public struct PairingCode: Sendable, Equatable {
    public let address: TailAddress
    public let key: PairingKey
    public var text: String { "DRIFT1|\(address.value)|\(key.encoded)" }

    public init(address: TailAddress, key: PairingKey) {
        self.address = address
        self.key = key
    }
    public init(text: String) throws {
        guard text.utf8.count <= 128 else { throw LinkError.notPaired }
        let parts = text.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "DRIFT1" else { throw LinkError.notPaired }
        address = try TailAddress(String(parts[1]))
        key = try PairingKey(encoded: String(parts[2]))
    }
}

public struct KeyStore: Sendable {
    private let account: String
    public init(account: String) { self.account = account }
    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "io.github.SnowfallHD.Drift.pairing",
         kSecAttrAccount: account, kSecAttrSynchronizable: false]
    }

    public func load() throws -> PairingKey? {
        var options = query
        options[kSecReturnData] = true
        options[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(options as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data else { throw LinkError.keychain }
        return try PairingKey(bytes)
    }

    public func save(_ key: PairingKey) throws {
        var options = query
        #if os(iOS)
        var error: Unmanaged<CFError>?
        guard let policy = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, &error)
        else { _ = error?.takeRetainedValue(); throw LinkError.keychain }
        options[kSecAttrAccessControl] = policy
        #endif
        options[kSecValueData] = key.bytes
        let status = SecItemAdd(options as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update = [kSecValueData: key.bytes] as CFDictionary
            guard SecItemUpdate(query as CFDictionary, update) == errSecSuccess else { throw LinkError.keychain }
        } else if status != errSecSuccess { throw LinkError.keychain }
    }

    public func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LinkError.keychain }
    }
}
