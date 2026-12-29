import Foundation
import Security
import RideCore

/// This iPhone's half of the partner pairing: the key the two phones share and whose iPhone this is. Kept in the
/// Keychain, never in iCloud or the App Group. The phone that made the key is its maker's; the phone that scanned
/// or typed it is the other person's.
struct PartnerPairing: Equatable {
    var key: PartnerKey
    /// Whose iPhone this is. Its app shows the code for the other person's phone and accepts codes made for this one.
    var owner: Rider

    private struct Stored: Codable { var key: Data; var owner: Rider }
    private static let service = AppBuild.id + ".partner"
    private static let account = "pairing-v1"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func load() -> PartnerPairing? {
        #if PREVIEW
        // The preview build never touches the Keychain: `-demoPaired` shows a paired phone with a fixed sample key.
        return Demo.flag("-demoPaired") ? PartnerPairing(key: PartnerKey(bytes: Data(1...10))!, owner: Demo.value("demoOwner").flatMap(Rider.init(rawValue:)) ?? HouseholdDirectory.savedRider("rider") ?? Rider.gallery[0]) : nil
        #else
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let stored = try? JSONDecoder().decode(Stored.self, from: data), let key = PartnerKey(bytes: stored.key) else { return nil }
        return PartnerPairing(key: key, owner: stored.owner)
        #endif
    }

    @discardableResult
    func save() -> Bool {
        #if PREVIEW
        return true
        #else
        guard let data = try? JSONEncoder().encode(Stored(key: key.bytes, owner: owner)) else { return false }
        var status = SecItemUpdate(Self.query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = Self.query
            add[kSecValueData as String] = data
            // Readable after the first unlock so a background wake-up can still check state; it travels with an
            // encrypted backup to a replacement phone, and never syncs through iCloud Keychain.
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            add[kSecAttrLabel as String] = "Pelotonal partner pairing"
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status == errSecSuccess
        #endif
    }

    static func remove() {
        #if !PREVIEW
        SecItemDelete(query as CFDictionary)
        #endif
    }

    /// The code this iPhone shows right now: the one that opens the other person's phone, the clock's or the one New
    /// Code made (`showing`).
    func codeForPartner(at date: Date, showing: PartnerCodeShowing = PartnerCodeShowing()) -> String {
        showing.code(key: key, for: owner.partner, at: date)
    }
}
