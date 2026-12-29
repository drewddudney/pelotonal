import Foundation
import Security
import RideCore

/// A bike this phone has paired with. The address and names live in UserDefaults; the game's token lives in the
/// Keychain (this device only, after first unlock), one item per bike.
struct PairedBike: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    /// What to call it: the Bonjour name when it was found that way, otherwise "Bike+".
    var name: String
    var host: String
    var port: Int
    /// The Bonjour service name it advertises, once seen.
    var service: String?
    /// The game's own id for the bike, if it ever sends one.
    var bikeID: String?
    var rider: String?
    var pairedAt: Date

    var target: ArcadeLink.Target { ArcadeLink.Target(host: host, port: port) }

    /// The Keychain account for this bike's token: the game's `bike_id` when it sent one, else this record's own id
    /// (bikes paired with a game that predates `bike_id`).
    var tokenAccount: String { bikeID.map { "bike_id:\($0)" } ?? id.uuidString }
}

enum ArcadePairing {
    /// The original household keeps its paired bikes through the upgrade.
    /// A different server gets separate local records and Keychain accounts.
    private static var suffix: String {
        guard let directory = HouseholdDirectory.cached() else { return ".unconfigured" }
        return directory.riders.contains(where: \.isSeeded) ? "" : "." + directory.scope
    }
    private static var bikesKey: String { "arcade.bikes" + suffix }
    private static var deviceKey: String { "arcade.device" + suffix }
    private static var service: String { AppBuild.id + ".ridearcade" + suffix }

    static func loadBikes() -> [PairedBike] {
        guard let data = UserDefaults.standard.data(forKey: bikesKey),
              let bikes = try? JSONDecoder().decode([PairedBike].self, from: data) else { return [] }
        // A bike whose token is gone (Keychain reset) isn't paired any more.
        return bikes.filter { token(for: $0.tokenAccount) != nil }
    }

    static func saveBikes(_ bikes: [PairedBike]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(bikes), forKey: bikesKey)
    }

    /// A random id for this phone, sent as `device` in `hello`. Not tied to the hardware.
    static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: deviceKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: deviceKey)
        return id
    }

    // MARK: Keychain

    static func token(for account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func setToken(_ token: String, for account: String) -> Bool {
        let data = Data(token.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(baseQuery(account) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery(account)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecAttrLabel as String] = "Ride Arcade controller key"
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status != errSecSuccess { arcadeLog.error("keychain: couldn't save the bike's key (\(status))") }
        return status == errSecSuccess
    }

    static func removeToken(for account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
