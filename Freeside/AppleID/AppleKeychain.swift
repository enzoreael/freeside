import Foundation
import Security
import Synchronization

/// The session and the made-up device. Both stay on this iPhone, are in no backup, and can only be read while it is unlocked.
nonisolated struct AppleKeychain: AnisetteIdentityStore {
    var service = "com.freeside.app.apple-id"

    func loadSession() -> SavedAccount? { read("account").flatMap { try? JSONDecoder().decode(SavedAccount.self, from: $0) } }
    func save(_ account: SavedAccount?) { write("account", account.flatMap { try? JSONEncoder().encode($0) }) }

    /// The same device every time. Signing out does not change it, or Apple would ask for a code more often.
    /// An identity saved with an older serial is moved to the current serial and provisioned again once.
    func load() -> AnisetteIdentity {
        if var known = read("device").flatMap({ try? JSONDecoder().decode(AnisetteIdentity.self, from: $0) }) {
            if known.serial != AnisetteIdentity.currentSerial {
                known.serial = AnisetteIdentity.currentSerial
                known.provisioning = nil
                save(known)
            }
            return known
        }
        let new = AnisetteIdentity()
        save(new)
        return new
    }

    func save(_ identity: AnisetteIdentity) { write("device", try? JSONEncoder().encode(identity)) }

    private func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name]
    }

    /// Should iOS ever refuse the Keychain, everything still works until Freeside is closed.
    private static let memory = Mutex<[String: Data]>([:])

    private func read(_ name: String) -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        return status == errSecSuccess ? result as? Data : Self.memory.withLock { $0["\(service)/\(name)"] }
    }

    private func write(_ name: String, _ data: Data?) {
        SecItemDelete(query(name) as CFDictionary)
        guard let data else { return Self.memory.withLock { $0["\(service)/\(name)"] = nil } }
        let status = SecItemAdd(query(name).merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil)
        Self.memory.withLock { $0["\(service)/\(name)"] = status == errSecSuccess ? nil : data }
    }
}

/// Who is signed in, and with which team.
nonisolated struct SavedAccount: Codable, Equatable, Sendable {
    let session: AppleSession
    let team: DeveloperTeam
}
