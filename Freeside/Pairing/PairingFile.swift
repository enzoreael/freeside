import CryptoKit
import Foundation

/// What lets Freeside talk to this iPhone as a computer would. It is a key, so it stays in Documents, is in no backup and is never logged.
nonisolated struct PairingFile: Equatable, Sendable {
    /// Written into the profile by Apple.
    let udid: String
    let data: Data

    enum Problem: Error { case unreadable, notPairing, withoutID }

    /// One that was made elsewhere. Both kinds are fine, the older one from a computer and the newer one for wireless pairing.
    init(_ data: Data) throws {
        guard data.count < 200_000, let plist = try? Plist.read(data, from: "pairing file") else { throw Problem.unreadable }
        let isNew = plist["private_key"] is Data && plist["public_key"] is Data && plist["identifier"] is String
        guard isNew || plist["HostID"] is String && plist["HostPrivateKey"] is Data else { throw Problem.notPairing }
        // The newer ones say nothing about the iPhone, unless Freeside made them.
        guard let udid = plist["UDID"] as? String, DeviceIdentity.isValid(udid) else { throw Problem.withoutID }
        (self.udid, self.data) = (udid, data)
    }

    /// The same content as other apps for it write, so it works there too. The UDID is ours, they skip it.
    init(key: Curve25519.Signing.PrivateKey, identifier: String, peer: PairedPhone) throws {
        udid = peer.udid
        data = try PropertyListSerialization.data(fromPropertyList: [
            "private_key": key.rawRepresentation, "public_key": key.publicKey.rawRepresentation, "identifier": identifier,
            "alt_irk": peer.recognitionKey, "UDID": peer.udid
        ] as [String: Any], format: .xml, options: 0)
    }

    static let name = "pairingFile.plist"
    static func place(in folder: URL = .documentsDirectory) -> URL { folder.appending(path: name) }

    static func saved(in folder: URL = .documentsDirectory) -> PairingFile? { (try? Data(contentsOf: place(in: folder))).flatMap { try? PairingFile($0) } }

    func save(in folder: URL = .documentsDirectory) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var place = Self.place(in: folder)
        #if os(iOS)
        try data.write(to: place, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: place, options: .atomic)
        #endif
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
    }
}

/// What the iPhone tells about itself once the code was right.
nonisolated struct PairedPhone: Equatable, Sendable {
    let udid: String
    let name: String
    let recognitionKey: Data
}
