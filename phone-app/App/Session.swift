import Foundation
import GymCore
import Security

/// Which gym the app shows: a server, the made-up one, or none yet.
@MainActor @Observable
final class Session {
    /// An address and its key. Both live in this phone's keychain and nowhere else.
    struct Login: Codable, Equatable {
        var address: ServerAddress
        var key: String
    }

    private(set) var store: GymStore?
    /// Set as soon as this phone has a key, also before its server ever answered.
    private(set) var login: Login?
    /// Why the server's people are not known yet.
    private(set) var problem: GymError?

    /// At launch: what was saved here first, and the server when there is nothing.
    func open() async {
        guard store == nil, login == nil, let login = Keychain.read() else { return }
        self.login = login
        await reopen()
    }

    func reopen() async {
        guard let login, let client = try? client(login) else { return }
        let saved = SavedAnswers(folder: Self.folder(login.address))
        if let household = try? await client.through(saved).household() {
            store = GymStore(client: client.through(KeepingTransport(NetworkTransport(), saved: saved)), saved: client.through(saved), household: household)
            return
        }
        problem = nil
        do { try await connect(address: login.address.text, key: login.key) } catch {
            // Leaving meanwhile, or another key: this answer isn't about the current one any more.
            if self.login == login { problem = error as? GymError }
        }
    }

    /// Checks an address and a key with the server, and keeps them only when it knows both.
    func connect(address: String, key: String) async throws {
        let login = try Login(address: ServerAddress(address), key: PhoneKey(key).text)
        let saved = SavedAnswers(folder: Self.folder(login.address))
        let live = try client(login).through(KeepingTransport(NetworkTransport(), saved: saved))
        let household = try await live.household()
        try Task.checkCancellation()
        guard Keychain.write(login) else { throw GymError.keyNotKept }
        if let old = self.login, old.address != login.address { forget(old.address, store) }
        self.login = login
        problem = nil
        store = GymStore(client: live, saved: live.through(saved), household: household)
    }

    func startDemo() async {
        let demo = GymClient(address: DemoGym.address, key: nil, transport: DemoGym())
        guard let household = try? await demo.household() else { return }
        store = GymStore(client: demo, saved: nil, household: household)
    }

    /// Out of the demo, or away from the server together with everything this phone saved from it.
    func leave() {
        if let store, store.isDemo {
            forget(store.address, store)
        } else {
            if let login { forget(login.address, store) }
            Keychain.erase()
            login = nil
        }
        store = nil
        problem = nil
    }

    /// Removes what was saved, and once more when the last request is over, because that one saves too.
    private func forget(_ address: ServerAddress, _ store: GymStore?) {
        let saved = SavedAnswers(folder: Self.folder(address))
        saved.forget()
        GymStore.forgetPerson(at: address)
        Pictures.shared.forget(address)
        Task { await store?.stop(); saved.forget() }
    }

    private func client(_ login: Login) throws -> GymClient { GymClient(address: login.address, key: try PhoneKey(login.key)) }

    private static func folder(_ address: ServerAddress) -> URL {
        URL.applicationSupportDirectory.appending(path: "answers").appending(path: address.folderName)
    }
}

private enum Keychain {
    private static let place: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "org.homegym.phone", kSecAttrAccount: "server"]

    static func read() -> Session.Login? {
        var found: CFTypeRef?
        let query = place.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(Session.Login.self, from: data)
    }

    static func write(_ login: Session.Login) -> Bool {
        guard let data = try? JSONEncoder().encode(login) else { return false }
        let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(place as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(place.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func erase() { SecItemDelete(place as CFDictionary) }
}
