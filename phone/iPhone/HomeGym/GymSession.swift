import Foundation
import Security
import RideCore

/// An address and its verified access method travel together. A saved token
/// belongs only to this installation and this exact companion address.
struct GymSession {
    let address: CompanionAddress
    let client: HomeGymClient
    /// What this gym said last, for when it can't be reached. The made-up one is never away.
    let saved: SavedAnswers?
    var offline: HomeGymClient? { saved.map { client.through($0.offline) } }
    var accessID: UUID? { client.accessID }

    init(address: CompanionAddress, token: String? = nil, id: UUID = UUID()) throws {
        self.address = address
        guard address != DemoGym.address else {
            client = HomeGymClient(baseURL: address.url, session: DemoGym.shared)
            saved = nil
            return
        }
        let gym = try token.map { try HomeGymClient(authorizing: address, token: $0, accessID: id) } ?? HomeGymClient(baseURL: address.url)
        let saved = SavedAnswers(for: address, accessID: gym.accessID)
        client = gym.through(saved)
        self.saved = saved
    }

    static func restore() -> GymSession? {
        let defaults = UserDefaults.standard
        #if PREVIEW
        let server = defaults.string(forKey: CompanionAddress.serverKey)
        #else
        let server = CompanionAddress.stored(in: defaults)
        #endif
        guard let server, let address = try? CompanionAddress(server) else { return nil }
        guard let saved = defaults.string(forKey: CompanionAddress.accessKey) else {
            return try? GymSession(address: address)
        }
        // A locked, missing or restored Keychain item is not permission to
        // silently connect as a different user through the network.
        guard let id = UUID(uuidString: saved),
              let token = TokenStore(scope: address.scope, id: id).read() else { return nil }
        return try? GymSession(address: address, token: token, id: id)
    }

    static func disconnect(from address: CompanionAddress) throws -> HouseholdDirectory {
        if let key = UserDefaults.standard.string(forKey: CompanionAddress.accessKey), let id = UUID(uuidString: key) {
            try TokenStore(scope: address.scope, id: id).remove()
        }
        return HouseholdDirectory.disconnect(from: address)
    }

    /// Called only after /me and the directory validate. Store the replacement
    /// first so a failed Keychain write leaves the working session intact.
    func save(token: String?, replacing previous: GymSession?) throws {
        let defaults = UserDefaults.standard
        if let token, let accessID {
            try TokenStore(scope: address.scope, id: accessID).save(token)
        }
        defaults.set(accessID?.uuidString, forKey: CompanionAddress.accessKey)
        defaults.set(address.url.absoluteString, forKey: CompanionAddress.serverKey)
        if let previous, let old = previous.accessID, old != accessID {
            try? TokenStore(scope: previous.address.scope, id: old).remove()
        }
    }
}

private struct TokenStore {
    let scope: String
    let id: UUID

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AppBuild.id + ".companion",
            kSecAttrAccount as String: "\(scope).\(id.uuidString)",
            kSecAttrSynchronizable as String: false
        ]
    }

    func read() -> String? {
        #if PREVIEW
        return nil
        #else
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
        #endif
    }

    func save(_ token: String) throws {
        #if PREVIEW
        throw HomeGymError.badToken
        #else
        var add = query
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData as String] = Data(token.utf8)
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw KeychainUnavailable() }
        #endif
    }

    func remove() throws {
        #if !PREVIEW
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw KeychainUnavailable() }
        #endif
    }

    private struct KeychainUnavailable: LocalizedError {
        var errorDescription: String? { "Couldn’t update access in Keychain. Unlock your iPhone and try again." }
    }
}
